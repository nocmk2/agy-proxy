import Darwin
import Foundation
import ServiceManagement

public struct ProxyEndpointStatus: Equatable, Sendable {
    public let isReachable: Bool
    public let mode: ProxyMode
    public let address: String
    public let listenerPID: Int?

    public init(isReachable: Bool, mode: ProxyMode, address: String, listenerPID: Int?) {
        self.isReachable = isReachable
        self.mode = mode
        self.address = address
        self.listenerPID = listenerPID
    }
}

public enum TunnelError: LocalizedError, Sendable {
    case unreachable(String)
    case configurationInvalid(String)

    public var errorDescription: String? {
        switch self {
        case .unreachable(let msg): msg
        case .configurationInvalid(let msg): msg
        }
    }
}

public enum TunnelManager {
    public static func xmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    public static func renderTunnelLaunchAgentPlist(
        settings: SSHTunnelSettings,
        paths: ConfigPaths
    ) -> String {
        let args = [
            "/usr/bin/ssh",
            "-NT",
            "-o", "BatchMode=yes",
            "-o", "ExitOnForwardFailure=yes",
            "-o", "ServerAliveInterval=\(max(5, settings.serverAliveInterval))",
            "-o", "ServerAliveCountMax=\(max(1, settings.serverAliveCountMax))",
            "-o", "TCPKeepAlive=yes",
            "-o", "ConnectTimeout=8",
            "-o", "ForwardAgent=no",
            "-o", "ControlMaster=no",
            "-o", "ControlPath=none",
            "-L", settings.forwardSpec,
            settings.sshHost.trimmingCharacters(in: .whitespacesAndNewlines),
        ]

        let argLines = args.map { "    <string>\(xmlEscape($0))</string>" }.joined(separator: "\n")
        let logPath = xmlEscape(paths.tunnelLogFile.path)

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>AssociatedBundleIdentifiers</key>
          <array>
            <string>\(xmlEscape(ConfigPaths.menubarAgentLabel))</string>
          </array>
          <key>Label</key>
          <string>\(xmlEscape(ConfigPaths.tunnelAgentLabel))</string>
          <key>ProgramArguments</key>
          <array>
        \(argLines)
          </array>
          <key>RunAtLoad</key>
          <true/>
          <key>KeepAlive</key>
          <true/>
          <key>ThrottleInterval</key>
          <integer>5</integer>
          <key>ProcessType</key>
          <string>Background</string>
          <key>StandardOutPath</key>
          <string>\(logPath)</string>
          <key>StandardErrorPath</key>
          <string>\(logPath)</string>
        </dict>
        </plist>
        """
    }

    public static func renderMenubarLaunchAgentPlist(executablePath: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>AssociatedBundleIdentifiers</key>
          <array>
            <string>\(xmlEscape(ConfigPaths.menubarAgentLabel))</string>
          </array>
          <key>Label</key>
          <string>\(xmlEscape(ConfigPaths.menubarAgentLabel))</string>
          <key>ProgramArguments</key>
          <array>
            <string>\(xmlEscape(executablePath))</string>
          </array>
          <key>RunAtLoad</key>
          <true/>
          <key>LimitLoadToSessionType</key>
          <string>Aqua</string>
          <key>ProcessType</key>
          <string>Interactive</string>
        </dict>
        </plist>
        """
    }

    public static func checkStatus(config: ProxyConfig) -> ProxyEndpointStatus {
        let host = config.activeProxyHost
        let port = config.activeProxyPort
        let open = CommandRunner.isTCPPortOpen(host: host, port: port, timeoutMilliseconds: 500)
        var pid: Int?
        if open && (host == "127.0.0.1" || host == "localhost" || host == "::1") {
            let res = CommandRunner.runSync(
                "/usr/sbin/lsof",
                arguments: ["-t", "-nP", "-iTCP:\(port)", "-sTCP:LISTEN"]
            )
            if res.status == 0, let first = res.output.split(whereSeparator: \.isNewline).first {
                pid = Int(first.trimmingCharacters(in: .whitespaces))
            }
        }
        return ProxyEndpointStatus(
            isReachable: open,
            mode: config.mode,
            address: config.activeDisplayAddress,
            listenerPID: pid
        )
    }

    public static func installOrUpdateTunnelAgent(config: ProxyConfig, paths: ConfigPaths) throws {
        guard config.mode == .sshTunnel else { return }
        try config.validate()
        let fm = FileManager.default
        try fm.createDirectory(at: paths.launchAgentsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.logsDir, withIntermediateDirectories: true)

        let plist = renderTunnelLaunchAgentPlist(settings: config.sshTunnel, paths: paths)
        try plist.write(to: paths.tunnelAgentPlist, atomically: true, encoding: .utf8)
    }

    public static func stopManagedTunnel(paths: ConfigPaths) {
        let guiDomain = "gui/\(getuid())"
        _ = CommandRunner.runSync("/bin/launchctl", arguments: ["bootout", "\(guiDomain)/\(ConfigPaths.tunnelAgentLabel)"])
        try? FileManager.default.removeItem(at: paths.tunnelAgentPlist)
    }

    @concurrent
    public static func ensureReady(config: ProxyConfig, paths: ConfigPaths) async throws {
        try config.validate()
        if CommandRunner.isTCPPortOpen(host: config.activeProxyHost, port: config.activeProxyPort, timeoutMilliseconds: 600) {
            return
        }

        switch config.mode {
        case .directProxy:
            throw TunnelError.unreachable(
                "Proxy endpoint \(config.activeDisplayAddress) is not reachable. Start your local proxy first (direct launch blocked)."
            )
        case .sshTunnel:
            try await reconnect(config: config, paths: paths)
        }
    }

    @concurrent
    public static func reconnect(config: ProxyConfig, paths: ConfigPaths) async throws {
        try config.validate()
        guard config.mode == .sshTunnel else {
            if CommandRunner.isTCPPortOpen(host: config.activeProxyHost, port: config.activeProxyPort, timeoutMilliseconds: 800) {
                return
            }
            throw TunnelError.unreachable("Proxy endpoint \(config.activeDisplayAddress) is not reachable.")
        }

        try installOrUpdateTunnelAgent(config: config, paths: paths)
        LogStore.append(
            "Reconnecting SSH tunnel to '\(config.sshTunnel.sshHost)' (\(config.sshTunnel.forwardSpec))…",
            to: paths.tunnelLogFile
        )
        let guiDomain = "gui/\(getuid())"
        let serviceTarget = "\(guiDomain)/\(ConfigPaths.tunnelAgentLabel)"

        // Reload cleanly so updated SSH host/port settings always take effect.
        _ = CommandRunner.runSync("/bin/launchctl", arguments: ["bootout", serviceTarget])
        try? await Task.sleep(for: .milliseconds(250))
        _ = CommandRunner.runSync("/bin/launchctl", arguments: ["bootstrap", guiDomain, paths.tunnelAgentPlist.path])

        for _ in 0..<80 {
            if CommandRunner.isTCPPortOpen(host: "127.0.0.1", port: config.sshTunnel.localPort, timeoutMilliseconds: 250) {
                let status = checkStatus(config: config)
                let pidText = status.listenerPID.map { " (PID \($0))" } ?? ""
                LogStore.append(
                    "SSH tunnel ready on 127.0.0.1:\(config.sshTunnel.localPort)\(pidText)",
                    to: paths.tunnelLogFile
                )
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }

        LogStore.append(
            "ERROR: SSH tunnel to '\(config.sshTunnel.sshHost)' timed out waiting for 127.0.0.1:\(config.sshTunnel.localPort)",
            to: paths.tunnelLogFile
        )

        let logHint = (try? String(contentsOf: paths.tunnelLogFile, encoding: .utf8))?
            .split(whereSeparator: \.isNewline)
            .suffix(5)
            .joined(separator: "\n") ?? ""
        let detail = logHint.isEmpty ? "" : "\n\nRecent tunnel log:\n\(logHint)"
        throw TunnelError.unreachable(
            "Unable to establish SSH tunnel to '\(config.sshTunnel.sshHost)' on 127.0.0.1:\(config.sshTunnel.localPort).\(detail)"
        )
    }

    public static func isLoginItemEnabled(paths: ConfigPaths) -> Bool {
        if Bundle.main.bundleURL.pathExtension == "app",
           SMAppService.mainApp.status == .enabled
        {
            return true
        }
        return FileManager.default.fileExists(atPath: paths.menubarAgentPlist.path)
    }

    public static func setLoginItemEnabled(_ enabled: Bool, executablePath: String, paths: ConfigPaths) throws {
        let guiDomain = "gui/\(getuid())"
        let serviceTarget = "\(guiDomain)/\(ConfigPaths.menubarAgentLabel)"

        // Prefer Apple's SMAppService.mainApp when running as a .app bundle so
        // System Settings -> Login Items displays the proper app icon and display name.
        if Bundle.main.bundleURL.pathExtension == "app" {
            _ = CommandRunner.runSync("/bin/launchctl", arguments: ["bootout", serviceTarget])
            try? FileManager.default.removeItem(at: paths.menubarAgentPlist)
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else if SMAppService.mainApp.status != .notRegistered {
                    try SMAppService.mainApp.unregister()
                }
                return
            } catch {
                // Fall through to LaunchAgent with AssociatedBundleIdentifiers if SMAppService rejects an ad-hoc build.
            }
        }

        if enabled {
            try FileManager.default.createDirectory(at: paths.launchAgentsDir, withIntermediateDirectories: true)
            let plist = renderMenubarLaunchAgentPlist(executablePath: executablePath)
            try plist.write(to: paths.menubarAgentPlist, atomically: true, encoding: .utf8)
            _ = CommandRunner.runSync("/bin/launchctl", arguments: ["enable", serviceTarget])
        } else {
            _ = CommandRunner.runSync("/bin/launchctl", arguments: ["bootout", serviceTarget])
            try? FileManager.default.removeItem(at: paths.menubarAgentPlist)
        }
    }
}
