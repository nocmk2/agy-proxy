import Foundation

public enum AppRunState: Equatable, Sendable {
    case missing
    case stopped
    case proxied(pid: Int)
    case outdated(pid: Int)
    case direct(pid: Int)
}

public enum AppLaunchError: LocalizedError, Sendable {
    case appNotInstalled(String)
    case runningConflict(AppRunState, String)
    case quitTimedOut(String)
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .appNotInstalled(let path):
            "Application not found: \(path)"
        case .runningConflict(let state, let name):
            switch state {
            case .direct(let pid):
                "\(name) is currently running without proxy (PID \(pid)). Restart it to apply proxy settings."
            case .outdated(let pid):
                "\(name) is currently running with outdated proxy or NO_PROXY rules (PID \(pid)). Restart it to apply the latest config."
            default:
                "\(name) is already running."
            }
        case .quitTimedOut(let name):
            "Timed out waiting for \(name) to quit. Please quit it manually and try again."
        case .launchFailed(let msg):
            msg
        }
    }
}

public enum ProcessInspector {
    public static func parseMainProcess(psOutput: String, executablePath: String) -> (pid: Int, command: String)? {
        for rawLine in psOutput.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            guard let firstSpace = trimmed.firstIndex(where: \.isWhitespace) else { continue }
            let pidString = String(trimmed[..<firstSpace])
            guard let pid = Int(pidString) else { continue }
            let command = trimmed[firstSpace...].trimmingCharacters(in: .whitespaces)
            if command.hasPrefix(executablePath), !command.contains("--type=") {
                return (pid, command)
            }
        }
        return nil
    }

    public static func classify(
        process: (pid: Int, command: String)?,
        expectedProxyURL: String,
        expectedChromiumBypass: String,
        appInstalled: Bool
    ) -> AppRunState {
        guard appInstalled else { return .missing }
        guard let process else { return .stopped }

        let cmd = process.command
        let hasProxy = cmd.contains("--proxy-server=\(expectedProxyURL)") && !cmd.contains("--no-proxy-server")
        if !hasProxy {
            return .direct(pid: process.pid)
        }
        if cmd.contains("--proxy-bypass-list=\(expectedChromiumBypass)") {
            return .proxied(pid: process.pid)
        }
        return .outdated(pid: process.pid)
    }

    public static func inspectStates(
        targets: [ManagedAppTarget],
        config: ProxyConfig,
        bypass: BypassRules
    ) -> [String: AppRunState] {
        let ps = CommandRunner.runSync("/bin/ps", arguments: ["-eo", "pid=,command="])
        let expectedProxy = config.activeProxyURL
        let expectedBypass = bypass.chromiumBypassList
        let fm = FileManager.default

        var states: [String: AppRunState] = [:]
        for target in targets {
            let installed = fm.fileExists(atPath: target.appPath)
            let proc = ps.status == 0 ? parseMainProcess(psOutput: ps.output, executablePath: target.executablePath) : nil
            states[target.id] = classify(
                process: proc,
                expectedProxyURL: expectedProxy,
                expectedChromiumBypass: expectedBypass,
                appInstalled: installed
            )
        }
        return states
    }

    public static func launchEnvironment(proxyURL: String, noProxy: String) -> [String: String] {
        [
            "HTTP_PROXY": proxyURL,
            "HTTPS_PROXY": proxyURL,
            "ALL_PROXY": proxyURL,
            "NO_PROXY": noProxy,
            "http_proxy": proxyURL,
            "https_proxy": proxyURL,
            "all_proxy": proxyURL,
            "no_proxy": noProxy,
            "NODE_USE_ENV_PROXY": "1",
        ]
    }

    public static func launchArguments(proxyURL: String, chromiumBypass: String, extraArgs: [String] = []) -> [String] {
        [
            "--proxy-server=\(proxyURL)",
            "--proxy-bypass-list=\(chromiumBypass)",
            "--disable-quic",
        ] + extraArgs
    }

    @concurrent
    public static func launch(
        target: ManagedAppTarget,
        config: ProxyConfig,
        bypass: BypassRules,
        paths: ConfigPaths,
        restartIfRunning: Bool = false
    ) async throws {
        guard FileManager.default.fileExists(atPath: target.appPath) else {
            throw AppLaunchError.appNotInstalled(target.appPath)
        }

        try await TunnelManager.ensureReady(config: config, paths: paths)

        let states = inspectStates(targets: [target], config: config, bypass: bypass)
        let currentState = states[target.id] ?? .stopped

        switch currentState {
        case .missing:
            throw AppLaunchError.appNotInstalled(target.appPath)
        case .proxied:
            if !restartIfRunning {
                _ = CommandRunner.runSync("/usr/bin/open", arguments: ["-a", target.appPath])
                return
            }
            try await quitGracefully(target: target)
        case .outdated, .direct:
            if !restartIfRunning {
                throw AppLaunchError.runningConflict(currentState, target.name)
            }
            try await quitGracefully(target: target)
        case .stopped:
            break
        }

        let env = launchEnvironment(proxyURL: config.activeProxyURL, noProxy: bypass.noProxyValue)
        let appArgs = launchArguments(proxyURL: config.activeProxyURL, chromiumBypass: bypass.chromiumBypassList)

        var openArgs = ["-a", target.appPath]
        for (key, value) in env.sorted(by: { $0.key < $1.key }) {
            openArgs.append("--env")
            openArgs.append("\(key)=\(value)")
        }
        openArgs.append("--args")
        openArgs.append(contentsOf: appArgs)

        let result = CommandRunner.runSync("/usr/bin/open", arguments: openArgs)
        if result.status != 0 {
            let errText = result.output.isEmpty ? "Failed to launch \(target.name) (exit \(result.status))." : result.output
            LogStore.append("ERROR launching \(target.name): \(errText)", to: paths.tunnelLogFile)
            throw AppLaunchError.launchFailed(errText)
        }
        LogStore.append(
            "\(restartIfRunning ? "Restarted" : "Launched") \(target.name) via \(config.activeProxyURL) (\(bypass.entries.count) NO_PROXY rules)",
            to: paths.tunnelLogFile
        )
    }

    @concurrent
    private static func quitGracefully(target: ManagedAppTarget) async throws {
        let escapedBundle = target.bundleIdentifier.replacingOccurrences(of: "\"", with: "\\\"")
        _ = CommandRunner.runSync(
            "/usr/bin/osascript",
            arguments: ["-e", "tell application id \"\(escapedBundle)\" to quit"]
        )

        for _ in 0..<80 {
            let ps = CommandRunner.runSync("/bin/ps", arguments: ["-eo", "pid=,command="])
            if parseMainProcess(psOutput: ps.output, executablePath: target.executablePath) == nil {
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        throw AppLaunchError.quitTimedOut(target.name)
    }
}
