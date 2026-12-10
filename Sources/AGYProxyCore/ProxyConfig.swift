import Foundation

public enum ProxyMode: String, Codable, CaseIterable, Sendable {
    case directProxy
    case sshTunnel

    public var displayName: String {
        switch self {
        case .directProxy: "Existing Proxy"
        case .sshTunnel: "Managed SSH Tunnel"
        }
    }
}

public enum ProxyScheme: String, Codable, CaseIterable, Sendable {
    case http
    case https
}

public struct DirectProxySettings: Codable, Equatable, Sendable {
    public var scheme: ProxyScheme
    public var host: String
    public var port: Int

    public init(scheme: ProxyScheme = .http, host: String = "127.0.0.1", port: Int = 7890) {
        self.scheme = scheme
        self.host = host
        self.port = port
    }

    public var authority: String {
        let formattedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return "\(formattedHost):\(port)"
    }

    public var url: String {
        "\(scheme.rawValue)://\(authority)"
    }
}

public struct SSHTunnelSettings: Codable, Equatable, Sendable {
    public var sshHost: String
    public var localPort: Int
    public var remoteHost: String
    public var remotePort: Int
    public var serverAliveInterval: Int
    public var serverAliveCountMax: Int

    public init(
        sshHost: String = "",
        localPort: Int = 17890,
        remoteHost: String = "127.0.0.1",
        remotePort: Int = 17890,
        serverAliveInterval: Int = 15,
        serverAliveCountMax: Int = 3
    ) {
        self.sshHost = sshHost
        self.localPort = localPort
        self.remoteHost = remoteHost
        self.remotePort = remotePort
        self.serverAliveInterval = serverAliveInterval
        self.serverAliveCountMax = serverAliveCountMax
    }

    public var forwardSpec: String {
        let formattedRemote = remoteHost.contains(":") && !remoteHost.hasPrefix("[") ? "[\(remoteHost)]" : remoteHost
        return "127.0.0.1:\(localPort):\(formattedRemote):\(remotePort)"
    }

    public var localURL: String {
        "http://127.0.0.1:\(localPort)"
    }
}

public struct ManagedAppTarget: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var appPath: String
    public var bundleIdentifier: String
    public var executablePath: String
    public var isBuiltIn: Bool

    public init(
        id: String,
        name: String,
        appPath: String,
        bundleIdentifier: String,
        executablePath: String,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.appPath = appPath
        self.bundleIdentifier = bundleIdentifier
        self.executablePath = executablePath
        self.isBuiltIn = isBuiltIn
    }

    public static let defaultTargets: [ManagedAppTarget] = [
        ManagedAppTarget(
            id: "antigravity",
            name: "Antigravity",
            appPath: "/Applications/Antigravity.app",
            bundleIdentifier: "com.google.antigravity",
            executablePath: "/Applications/Antigravity.app/Contents/MacOS/Antigravity",
            isBuiltIn: true
        ),
        ManagedAppTarget(
            id: "antigravity-ide",
            name: "Antigravity IDE",
            appPath: "/Applications/Antigravity IDE.app",
            bundleIdentifier: "com.google.antigravity-ide",
            executablePath: "/Applications/Antigravity IDE.app/Contents/MacOS/Electron",
            isBuiltIn: true
        ),
    ]

    public static func inspectAppBundle(at appURL: URL) throws -> ManagedAppTarget {
        let standardized = appURL.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app" else {
            throw ProxyConfigError.invalidAppBundle("Selected item is not a .app bundle.")
        }

        let plistURL = standardized.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            throw ProxyConfigError.invalidAppBundle("Cannot read Contents/Info.plist from \(standardized.lastPathComponent).")
        }

        guard let bundleID = plist["CFBundleIdentifier"] as? String, !bundleID.isEmpty,
              let executableName = plist["CFBundleExecutable"] as? String, !executableName.isEmpty
        else {
            throw ProxyConfigError.invalidAppBundle("Info.plist is missing CFBundleIdentifier or CFBundleExecutable.")
        }

        let displayName = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? standardized.deletingPathExtension().lastPathComponent

        let executablePath = standardized
            .appendingPathComponent("Contents/MacOS")
            .appendingPathComponent(executableName)
            .path

        let slug = bundleID.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return ManagedAppTarget(
            id: String(slug),
            name: displayName,
            appPath: standardized.path,
            bundleIdentifier: bundleID,
            executablePath: executablePath,
            isBuiltIn: false
        )
    }
}

public enum ProxyConfigError: LocalizedError, Equatable, Sendable {
    case invalidHost(String)
    case invalidPort(String, Int)
    case invalidSSHHost(String)
    case invalidAppBundle(String)
    case invalidURL(String)

    public var errorDescription: String? {
        switch self {
        case .invalidHost(let value):
            "Invalid proxy host: \(value.isEmpty ? "(empty)" : value)"
        case .invalidPort(let field, let port):
            "Invalid \(field): \(port). Port must be between 1 and 65535."
        case .invalidSSHHost(let value):
            "Invalid SSH host alias: \(value.isEmpty ? "(empty)" : value). Use a host alias from ~/.ssh/config or user@host."
        case .invalidAppBundle(let msg):
            msg
        case .invalidURL(let value):
            "Invalid URL: \(value)"
        }
    }
}

public struct ProxyConfig: Codable, Equatable, Sendable {
    public var mode: ProxyMode
    public var directProxy: DirectProxySettings
    public var sshTunnel: SSHTunnelSettings
    public var targets: [ManagedAppTarget]
    public var probeExternalURL: String
    public var probeDirectURL: String
    public var cliBinaryPath: String

    public init(
        mode: ProxyMode = .directProxy,
        directProxy: DirectProxySettings = DirectProxySettings(),
        sshTunnel: SSHTunnelSettings = SSHTunnelSettings(),
        targets: [ManagedAppTarget] = ManagedAppTarget.defaultTargets,
        probeExternalURL: String = "https://antigravity.google/",
        probeDirectURL: String = "",
        cliBinaryPath: String = "~/.local/bin/agy"
    ) {
        self.mode = mode
        self.directProxy = directProxy
        self.sshTunnel = sshTunnel
        self.targets = targets
        self.probeExternalURL = probeExternalURL
        self.probeDirectURL = probeDirectURL
        self.cliBinaryPath = cliBinaryPath
    }

    public var activeProxyURL: String {
        switch mode {
        case .directProxy: directProxy.url
        case .sshTunnel: sshTunnel.localURL
        }
    }

    public var activeProxyHost: String {
        switch mode {
        case .directProxy: directProxy.host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        case .sshTunnel: "127.0.0.1"
        }
    }

    public var activeProxyPort: Int {
        switch mode {
        case .directProxy: directProxy.port
        case .sshTunnel: sshTunnel.localPort
        }
    }

    public var activeDisplayAddress: String {
        switch mode {
        case .directProxy:
            directProxy.scheme == .http ? directProxy.authority : directProxy.url
        case .sshTunnel:
            "127.0.0.1:\(sshTunnel.localPort)"
        }
    }

    public func resolvedCLIBinaryPath(homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        let trimmed = cliBinaryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("~/") {
            return homeDirectory + String(trimmed.dropFirst())
        }
        return trimmed
    }

    public func validate() throws {
        switch mode {
        case .directProxy:
            let host = directProxy.host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isValidHostToken(host) else {
                throw ProxyConfigError.invalidHost(host)
            }
            guard (1...65535).contains(directProxy.port) else {
                throw ProxyConfigError.invalidPort("proxy port", directProxy.port)
            }
        case .sshTunnel:
            let sshHost = sshTunnel.sshHost.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isValidSSHHostToken(sshHost) else {
                throw ProxyConfigError.invalidSSHHost(sshHost)
            }
            guard (1...65535).contains(sshTunnel.localPort) else {
                throw ProxyConfigError.invalidPort("local port", sshTunnel.localPort)
            }
            let remoteHost = sshTunnel.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isValidHostToken(remoteHost) else {
                throw ProxyConfigError.invalidHost(remoteHost)
            }
            guard (1...65535).contains(sshTunnel.remotePort) else {
                throw ProxyConfigError.invalidPort("remote port", sshTunnel.remotePort)
            }
        }

        let ext = probeExternalURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ext.isEmpty, !Self.isValidHTTPURL(ext) {
            throw ProxyConfigError.invalidURL(ext)
        }
        let dir = probeDirectURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dir.isEmpty, !Self.isValidHTTPURL(dir) {
            throw ProxyConfigError.invalidURL(dir)
        }
    }

    private static func isValidHostToken(_ raw: String) -> Bool {
        guard !raw.isEmpty, raw.count <= 253 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-:[]")
        return raw.unicodeScalars.allSatisfy { allowed.contains($0) } && !raw.hasPrefix("-")
    }

    private static func isValidSSHHostToken(_ raw: String) -> Bool {
        guard !raw.isEmpty, raw.count <= 253 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-@:")
        return raw.unicodeScalars.allSatisfy { allowed.contains($0) } && !raw.hasPrefix("-")
    }

    private static func isValidHTTPURL(_ raw: String) -> Bool {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty
        else { return false }
        return true
    }
}

public struct ConfigPaths: Equatable, Sendable {
    public let configDir: URL
    public let launchAgentsDir: URL
    public let sshDir: URL
    public let homeDir: URL

    public static let tunnelAgentLabel = "local.agy-proxy.ssh-tunnel"
    public static let menubarAgentLabel = "local.agy-proxy.menubar"

    public static var standard: ConfigPaths {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ConfigPaths(
            configDir: home.appendingPathComponent(".config/agy-proxy", isDirectory: true),
            launchAgentsDir: home.appendingPathComponent("Library/LaunchAgents", isDirectory: true),
            sshDir: home.appendingPathComponent(".ssh", isDirectory: true),
            homeDir: home
        )
    }

    public init(configDir: URL, launchAgentsDir: URL, sshDir: URL, homeDir: URL) {
        self.configDir = configDir
        self.launchAgentsDir = launchAgentsDir
        self.sshDir = sshDir
        self.homeDir = homeDir
    }

    public var configFile: URL { configDir.appendingPathComponent("config.json") }
    public var noProxyFile: URL { configDir.appendingPathComponent("no_proxy.list") }
    public var runtimeEnvFile: URL { configDir.appendingPathComponent("runtime.env") }
    public var binDir: URL { configDir.appendingPathComponent("bin", isDirectory: true) }
    public var logsDir: URL { configDir.appendingPathComponent("logs", isDirectory: true) }
    public var cliWrapperFile: URL { binDir.appendingPathComponent("agy") }
    public var tunnelLogFile: URL { logsDir.appendingPathComponent("tunnel.log") }
    public var tunnelAgentPlist: URL { launchAgentsDir.appendingPathComponent("\(Self.tunnelAgentLabel).plist") }
    public var menubarAgentPlist: URL { launchAgentsDir.appendingPathComponent("\(Self.menubarAgentLabel).plist") }
    public func controlSocket(localPort: Int) -> URL {
        sshDir.appendingPathComponent("agy-proxy-\(localPort).sock")
    }
}

public struct ConfigStore: Sendable {
    public let paths: ConfigPaths

    public init(paths: ConfigPaths = .standard) {
        self.paths = paths
    }

    public func load() -> (config: ProxyConfig, bypass: BypassRules) {
        let fm = FileManager.default
        let config: ProxyConfig
        if let data = try? Data(contentsOf: paths.configFile),
           let decoded = try? JSONDecoder().decode(ProxyConfig.self, from: data)
        {
            config = decoded
        } else {
            config = ProxyConfig()
        }

        let bypass: BypassRules
        if fm.fileExists(atPath: paths.noProxyFile.path),
           let text = try? String(contentsOf: paths.noProxyFile, encoding: .utf8)
        {
            bypass = BypassRules.parse(text: text)
        } else {
            bypass = .default
        }

        return (config, bypass)
    }

    public func save(config: ProxyConfig, bypass: BypassRules) throws {
        try config.validate()

        let fm = FileManager.default
        try fm.createDirectory(at: paths.configDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.logsDir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let configData = try encoder.encode(config)
        try configData.write(to: paths.configFile, options: .atomic)

        try bypass.serializedListFile.write(to: paths.noProxyFile, atomically: true, encoding: .utf8)

        let runtimeEnv = Self.renderRuntimeEnv(config: config, bypass: bypass, paths: paths)
        try runtimeEnv.write(to: paths.runtimeEnvFile, atomically: true, encoding: .utf8)
    }

    public static func renderRuntimeEnv(config: ProxyConfig, bypass: BypassRules, paths: ConfigPaths) -> String {
        func quote(_ value: String) -> String {
            "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }

        let lines = [
            "# Auto-generated by AGY Proxy. Sourced by the agy CLI wrapper.",
            "AGY_PROXY_MODE=\(quote(config.mode.rawValue))",
            "AGY_PROXY_URL=\(quote(config.activeProxyURL))",
            "AGY_PROXY_HOST=\(quote(config.activeProxyHost))",
            "AGY_PROXY_PORT=\(quote(String(config.activeProxyPort)))",
            "AGY_PROXY_SSH_HOST=\(quote(config.sshTunnel.sshHost))",
            "AGY_PROXY_REMOTE_HOST=\(quote(config.sshTunnel.remoteHost))",
            "AGY_PROXY_REMOTE_PORT=\(quote(String(config.sshTunnel.remotePort)))",
            "AGY_PROXY_SSH_ALIVE_INTERVAL=\(quote(String(config.sshTunnel.serverAliveInterval)))",
            "AGY_PROXY_SSH_ALIVE_COUNT=\(quote(String(config.sshTunnel.serverAliveCountMax)))",
            "AGY_PROXY_LAUNCHD_LABEL=\(quote(ConfigPaths.tunnelAgentLabel))",
            "AGY_PROXY_LAUNCHD_PLIST=\(quote(paths.tunnelAgentPlist.path))",
            "AGY_PROXY_NO_PROXY_FILE=\(quote(paths.noProxyFile.path))",
            "AGY_PROXY_NO_PROXY=\(quote(bypass.noProxyValue))",
            "AGY_PROXY_CHROMIUM_BYPASS=\(quote(bypass.chromiumBypassList))",
            "AGY_PROXY_REAL_CLI=\(quote(config.resolvedCLIBinaryPath(homeDirectory: paths.homeDir.path)))",
            "",
        ]
        return lines.joined(separator: "\n")
    }
}
