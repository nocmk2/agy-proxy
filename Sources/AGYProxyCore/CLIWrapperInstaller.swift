import Foundation

public struct CLIWrapperStatus: Equatable, Sendable {
    public let isInstalled: Bool
    public let isUpToDate: Bool
    public let wrapperPath: String
    public let realCLIExists: Bool
    public let realCLIPath: String
}

public enum CLIWrapperInstaller {
    public static let marker = "# agy-proxy-cli-wrapper:v1"

    public static func renderWrapperScript(paths: ConfigPaths) -> String {
        let envPath = paths.runtimeEnvFile.path.replacingOccurrences(of: "'", with: "'\\''")
        return """
        #!/bin/zsh
        \(marker)
        # Fail-closed proxy wrapper for Antigravity CLI (agy).
        # Managed by AGY Proxy. Reads shared config from ~/.config/agy-proxy/runtime.env & no_proxy.list.

        set -euo pipefail

        RUNTIME_ENV='\(envPath)'
        if [[ -r "$RUNTIME_ENV" ]]; then
          source "$RUNTIME_ENV"
        fi

        real_agy="${AGY_PROXY_REAL_CLI:-$HOME/.local/bin/agy}"
        if [[ ! -x "$real_agy" ]]; then
          print -u2 -- "agy: real binary not found or not executable: $real_agy"
          exit 127
        fi

        case "${1:-}" in
          -h|--help|help|--version)
            exec "$real_agy" "$@"
            ;;
        esac

        proxy_mode="${AGY_PROXY_MODE:-directProxy}"
        proxy_url="${AGY_PROXY_URL:-http://127.0.0.1:7890}"
        proxy_host="${AGY_PROXY_HOST:-127.0.0.1}"
        proxy_port="${AGY_PROXY_PORT:-7890}"

        port_ready() {
          /usr/bin/nc -z -w 1 "$proxy_host" "$proxy_port" >/dev/null 2>&1
        }

        wait_port() {
          local tries="${1:-80}"
          local i=0
          while (( i < tries )); do
            port_ready && return 0
            /bin/sleep 0.1
            (( i += 1 ))
          done
          return 1
        }

        if ! port_ready; then
          if [[ "$proxy_mode" == "sshTunnel" && -n "${AGY_PROXY_SSH_HOST:-}" ]]; then
            (
              local lock_fd
              zmodload zsh/system || exit 1
              mkdir -p "$HOME/.ssh" || exit 1
              local lock_file="$HOME/.ssh/agy-proxy-${proxy_port}.lock"
              : >> "$lock_file" || exit 1
              zsystem flock -t 15 -f lock_fd "$lock_file" || exit 1

              port_ready && exit 0

              local gui_domain="gui/$(/usr/bin/id -u)"
              local label="${AGY_PROXY_LAUNCHD_LABEL:-local.agy-proxy.ssh-tunnel}"
              local plist="${AGY_PROXY_LAUNCHD_PLIST:-$HOME/Library/LaunchAgents/${label}.plist}"
              if [[ -f "$plist" ]]; then
                if /bin/launchctl print "${gui_domain}/${label}" >/dev/null 2>&1; then
                  /bin/launchctl kickstart -k "${gui_domain}/${label}" >/dev/null 2>&1 || true
                else
                  /bin/launchctl bootstrap "$gui_domain" "$plist" >/dev/null 2>&1 || true
                fi
                wait_port 80 && exit 0
              fi

              local sock="$HOME/.ssh/agy-proxy-${proxy_port}.sock"
              typeset -a ssh_cmd=(/usr/bin/ssh -S "$sock" -o BatchMode=yes -o ConnectTimeout=8)
              "${ssh_cmd[@]}" -O exit "$AGY_PROXY_SSH_HOST" >/dev/null 2>&1 || true
              "${ssh_cmd[@]}" -fNT \
                -o ControlMaster=auto \
                -o ExitOnForwardFailure=yes \
                -o ServerAliveInterval="${AGY_PROXY_SSH_ALIVE_INTERVAL:-15}" \
                -o ServerAliveCountMax="${AGY_PROXY_SSH_ALIVE_COUNT:-3}" \
                -o ForwardAgent=no \
                -L "127.0.0.1:${proxy_port}:${AGY_PROXY_REMOTE_HOST:-127.0.0.1}:${AGY_PROXY_REMOTE_PORT:-17890}" \
                "$AGY_PROXY_SSH_HOST" || exit 1

              wait_port 25
            ) || {
              print -u2 -- "agy: SSH tunnel to ${AGY_PROXY_SSH_HOST} (127.0.0.1:${proxy_port}) is unreachable; blocking direct connection."
              exit 1
            }
          else
            print -u2 -- "agy: proxy ${proxy_url} is unreachable; blocking direct connection."
            exit 1
          fi
        fi

        # Always read no_proxy.list live so manual edits take effect immediately.
        build_no_proxy() {
          setopt local_options extended_glob
          typeset -a entries=()
          typeset -A seen=()
          typeset -a out=()
          local list_file="${AGY_PROXY_NO_PROXY_FILE:-$HOME/.config/agy-proxy/no_proxy.list}"

          if [[ -r "$list_file" ]]; then
            local line token
            while IFS= read -r line || [[ -n "$line" ]]; do
              line="${line%%\\#*}"
              for token in ${(s:,:)line}; do
                token="${token##[[:space:]]##}"
                token="${token%%[[:space:]]##}"
                [[ -n "$token" ]] && entries+=("$token")
              done
            done < "$list_file"
          elif [[ -n "${AGY_PROXY_NO_PROXY:-}" ]]; then
            entries=(${(s:,:)AGY_PROXY_NO_PROXY})
          else
            entries=(localhost 127.0.0.1 ::1)
          fi

          local prev="${NO_PROXY:-${no_proxy:-}}"
          if [[ -n "$prev" ]]; then
            local item
            for item in ${(s:,:)prev}; do
              item="${item##[[:space:]]##}"
              item="${item%%[[:space:]]##}"
              [[ -n "$item" ]] && entries+=("$item")
            done
          fi

          local e
          for e in "${entries[@]}"; do
            [[ -n "${seen[$e]:-}" ]] && continue
            seen[$e]=1
            out+=("$e")
          done
          print -r -- "${(j:,:)out}"
        }

        bypass_value="$(build_no_proxy)"
        export HTTP_PROXY="$proxy_url"
        export HTTPS_PROXY="$proxy_url"
        export ALL_PROXY="$proxy_url"
        export NO_PROXY="$bypass_value"
        export http_proxy="$proxy_url"
        export https_proxy="$proxy_url"
        export all_proxy="$proxy_url"
        export no_proxy="$bypass_value"

        exec "$real_agy" "$@"
        """
    }

    public static func install(config: ProxyConfig, bypass: BypassRules, paths: ConfigPaths) throws -> URL {
        let store = ConfigStore(paths: paths)
        try store.save(config: config, bypass: bypass)

        let fm = FileManager.default
        try fm.createDirectory(at: paths.binDir, withIntermediateDirectories: true)
        let script = renderWrapperScript(paths: paths)
        try script.write(to: paths.cliWrapperFile, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: paths.cliWrapperFile.path)
        return paths.cliWrapperFile
    }

    public static func uninstall(paths: ConfigPaths) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: paths.cliWrapperFile.path) {
            try fm.removeItem(at: paths.cliWrapperFile)
        }
    }

    public static func status(config: ProxyConfig, paths: ConfigPaths) -> CLIWrapperStatus {
        let fm = FileManager.default
        let installed = fm.fileExists(atPath: paths.cliWrapperFile.path)
        let expected = renderWrapperScript(paths: paths)
        let current = try? String(contentsOf: paths.cliWrapperFile, encoding: .utf8)
        let realPath = config.resolvedCLIBinaryPath(homeDirectory: paths.homeDir.path)
        return CLIWrapperStatus(
            isInstalled: installed,
            isUpToDate: installed && current == expected,
            wrapperPath: paths.cliWrapperFile.path,
            realCLIExists: fm.isExecutableFile(atPath: realPath),
            realCLIPath: realPath
        )
    }

    public static var shellPathSnippet: String {
        #"export PATH="$HOME/.config/agy-proxy/bin:$PATH""#
    }
}
