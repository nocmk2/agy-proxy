import AGYProxyCore
import Foundation
import Testing

@Suite("BypassRules")
struct BypassRulesTests {
    @Test func parsesCommentsCommasAndDeduplicates() {
        let input = """
        # Loopback
        localhost, 127.0.0.1
        ::1 # IPv6 loopback

        .corp.example.com
        localhost
        10.0.0.0/8 # private CIDR
        .local
        """
        let rules = BypassRules.parse(text: input)
        #expect(rules.entries == [
            "localhost",
            "127.0.0.1",
            "::1",
            ".corp.example.com",
            "10.0.0.0/8",
            ".local",
        ])
        #expect(rules.noProxyValue == "localhost,127.0.0.1,::1,.corp.example.com,10.0.0.0/8,.local")
        #expect(
            rules.chromiumBypassList
                == "localhost;127.0.0.1;[::1];*.corp.example.com;corp.example.com;10.0.0.0/8;*.local"
        )
    }

    @Test func fallsBackToLoopbackWhenEmpty() {
        let rules = BypassRules.parse(text: "# only comments\n\n")
        #expect(rules.entries == ["localhost", "127.0.0.1", "::1"])
    }

    @Test func mergesExternalHeaderWithoutDuplicates() {
        let base = BypassRules(entries: ["localhost", "127.0.0.1"])
        let merged = base.merged(with: "127.0.0.1, .internal.example.org, 192.168.0.0/16")
        #expect(merged.entries == ["localhost", "127.0.0.1", ".internal.example.org", "192.168.0.0/16"])
    }
}

@Suite("ProxyConfig & ConfigStore")
struct ProxyConfigTests {
    @Test func rejectsUnsafeSSHHostAndInvalidPorts() {
        var cfg = ProxyConfig(
            mode: .sshTunnel,
            sshTunnel: SSHTunnelSettings(sshHost: "-oProxyCommand=evil", localPort: 17890)
        )
        #expect(throws: ProxyConfigError.self) {
            try cfg.validate()
        }

        cfg.sshTunnel.sshHost = "vps; rm -rf /"
        #expect(throws: ProxyConfigError.self) {
            try cfg.validate()
        }

        cfg.sshTunnel.sshHost = "my-sg-vps"
        cfg.sshTunnel.localPort = 70000
        #expect(throws: ProxyConfigError.self) {
            try cfg.validate()
        }

        cfg.sshTunnel.localPort = 17890
        #expect(throws: Never.self) {
            try cfg.validate()
        }
    }

    @Test func roundTripsConfigAndGeneratesValidRuntimeEnv() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agy-proxy-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let paths = ConfigPaths(
            configDir: root.appendingPathComponent("config"),
            launchAgentsDir: root.appendingPathComponent("agents"),
            sshDir: root.appendingPathComponent("ssh"),
            homeDir: root
        )
        let store = ConfigStore(paths: paths)
        let config = ProxyConfig(
            mode: .sshTunnel,
            sshTunnel: SSHTunnelSettings(sshHost: "my-vps", localPort: 17890, remoteHost: "127.0.0.1", remotePort: 17890),
            probeExternalURL: "https://antigravity.google/",
            probeDirectURL: "https://git.corp.example.com/"
        )
        let bypass = BypassRules(entries: ["localhost", "127.0.0.1", "::1", ".corp.example.com"])

        try store.save(config: config, bypass: bypass)
        let loaded = store.load()
        #expect(loaded.config == config)
        #expect(loaded.bypass == bypass)

        // Verify generated runtime.env passes zsh syntax check.
        let syntax = CommandRunner.runSync("/bin/zsh", arguments: ["-n", paths.runtimeEnvFile.path])
        #expect(syntax.status == 0)
    }

    @Test func inspectsCustomAppBundle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agy-appbundle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let appURL = root.appendingPathComponent("SampleTool.app")
        let contents = appURL.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleIdentifier": "org.example.sampletool",
            "CFBundleDisplayName": "Sample Tool",
            "CFBundleExecutable": "SampleBin",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))

        let target = try ManagedAppTarget.inspectAppBundle(at: appURL)
        #expect(target.name == "Sample Tool")
        #expect(target.bundleIdentifier == "org.example.sampletool")
        #expect(target.executablePath == appURL.appendingPathComponent("Contents/MacOS/SampleBin").path)
        #expect(!target.isBuiltIn)
    }
}

@Suite("TunnelManager")
struct TunnelManagerTests {
    @Test func rendersValidLaunchAgentPlist() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agy-plist-\(UUID().uuidString)")
        let paths = ConfigPaths(
            configDir: root.appendingPathComponent("config"),
            launchAgentsDir: root.appendingPathComponent("agents"),
            sshDir: root.appendingPathComponent("ssh"),
            homeDir: root
        )
        let settings = SSHTunnelSettings(sshHost: "sg-vps", localPort: 17890, remoteHost: "127.0.0.1", remotePort: 17890)
        let xml = TunnelManager.renderTunnelLaunchAgentPlist(settings: settings, paths: paths)
        let data = try #require(xml.data(using: .utf8))
        let parsed = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        let dict = try #require(parsed)
        #expect(dict["Label"] as? String == ConfigPaths.tunnelAgentLabel)
        #expect(dict["KeepAlive"] as? Bool == true)
        #expect(dict["AssociatedBundleIdentifiers"] as? [String] == [ConfigPaths.menubarAgentLabel])
        let args = try #require(dict["ProgramArguments"] as? [String])
        #expect(args.contains("127.0.0.1:17890:127.0.0.1:17890"))
        #expect(args.last == "sg-vps")
    }
}

@Suite("ProcessInspector")
struct ProcessInspectorTests {
    @Test func ignoresHelperProcessesAndClassifiesRunStates() {
        let execPath = "/Applications/Antigravity.app/Contents/MacOS/Antigravity"
        let psOut = """
          101 /Applications/Antigravity.app/Contents/MacOS/Antigravity --type=renderer --proxy-server=http://127.0.0.1:17890
          202 /Applications/Antigravity.app/Contents/MacOS/Antigravity --proxy-server=http://127.0.0.1:17890 --proxy-bypass-list=localhost;127.0.0.1;[::1];*.corp.example.com;corp.example.com --disable-quic
        """
        let proc = ProcessInspector.parseMainProcess(psOutput: psOut, executablePath: execPath)
        #expect(proc?.pid == 202)

        let expectedBypass = "localhost;127.0.0.1;[::1];*.corp.example.com;corp.example.com"
        #expect(
            ProcessInspector.classify(
                process: proc,
                expectedProxyURL: "http://127.0.0.1:17890",
                expectedChromiumBypass: expectedBypass,
                appInstalled: true
            ) == .proxied(pid: 202)
        )

        #expect(
            ProcessInspector.classify(
                process: proc,
                expectedProxyURL: "http://127.0.0.1:17890",
                expectedChromiumBypass: "localhost;127.0.0.1;[::1];*.other.example.com;other.example.com",
                appInstalled: true
            ) == .outdated(pid: 202)
        )

        #expect(
            ProcessInspector.classify(
                process: (pid: 303, command: execPath),
                expectedProxyURL: "http://127.0.0.1:17890",
                expectedChromiumBypass: expectedBypass,
                appInstalled: true
            ) == .direct(pid: 303)
        )

        #expect(
            ProcessInspector.classify(
                process: nil,
                expectedProxyURL: "http://127.0.0.1:17890",
                expectedChromiumBypass: expectedBypass,
                appInstalled: false
            ) == .missing
        )
    }
}

@Suite("CLIWrapperInstaller")
struct CLIWrapperInstallerTests {
    @Test func installsValidFailClosedWrapperAndPassesSyntaxCheck() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agy-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let paths = ConfigPaths(
            configDir: root.appendingPathComponent("config"),
            launchAgentsDir: root.appendingPathComponent("agents"),
            sshDir: root.appendingPathComponent("ssh"),
            homeDir: root
        )

        // Create a mock real `agy` binary.
        let mockRealCLI = root.appendingPathComponent("mock-agy")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "#!/bin/zsh\nprint -- \"OK:$HTTPS_PROXY:$NO_PROXY\"\n".write(to: mockRealCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockRealCLI.path)

        // Point directProxy to an unused localhost port so fail-closed triggers cleanly.
        let config = ProxyConfig(
            mode: .directProxy,
            directProxy: DirectProxySettings(scheme: .http, host: "127.0.0.1", port: 59997),
            cliBinaryPath: mockRealCLI.path
        )
        let bypass = BypassRules(entries: ["localhost", "127.0.0.1", "::1", ".corp.example.com"])

        let wrapperURL = try CLIWrapperInstaller.install(config: config, bypass: bypass, paths: paths)
        let status = CLIWrapperInstaller.status(config: config, paths: paths)
        #expect(status.isInstalled)
        #expect(status.isUpToDate)
        #expect(status.realCLIExists)

        let syntax = CommandRunner.runSync("/bin/zsh", arguments: ["-n", wrapperURL.path])
        #expect(syntax.status == 0)

        // --version bypasses proxy check and passes straight to mock real binary.
        let versionRes = CommandRunner.runSync(wrapperURL.path, arguments: ["--version"])
        #expect(versionRes.status == 0)

        // Normal invocation fails closed when proxy port is unreachable.
        let failClosed = CommandRunner.runSync(wrapperURL.path, arguments: ["chat"])
        #expect(failClosed.status != 0)
        #expect(failClosed.output.contains("blocking direct connection"))

        try CLIWrapperInstaller.uninstall(paths: paths)
        #expect(!CLIWrapperInstaller.status(config: config, paths: paths).isInstalled)
    }
}

@Suite("LogStore")
struct LogStoreTests {
    @Test func appendsTimestampedLinesAndRotatesWhenExceedingLimit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agy-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let logURL = root.appendingPathComponent("logs/tunnel.log")

        LogStore.append("line-1", to: logURL, maxBytes: 120, keepBytes: 60)
        LogStore.append("line-2\nline-3", to: logURL, maxBytes: 120, keepBytes: 60)
        let initial = try String(contentsOf: logURL, encoding: .utf8)
        #expect(initial.contains("] line-1"))
        #expect(initial.contains("] line-2"))
        #expect(initial.contains("] line-3"))

        for i in 4...12 {
            LogStore.append("entry-\(i)-padding-payload", to: logURL, maxBytes: 120, keepBytes: 60)
        }
        let rotated = try String(contentsOf: logURL, encoding: .utf8)
        #expect(rotated.utf8.count <= 180)
        #expect(rotated.contains("entry-12-padding-payload"))
        #expect(!rotated.contains("] line-1"))
    }
}

@Suite("UpdateChecker")
struct UpdateCheckerTests {
    @Test func comparesSemanticVersionsAndRejectsInvalidOnes() {
        #expect(ReleaseVersion("v0.1.0")! < ReleaseVersion("v0.1.1")!)
        #expect(ReleaseVersion("0.1.9")! < ReleaseVersion("0.2.0")!)
        #expect(ReleaseVersion("0.9.9")! < ReleaseVersion("1.0.0")!)
        #expect(ReleaseVersion("v1.2.3") == ReleaseVersion("1.2.3"))
        #expect(ReleaseVersion("v01.0.0") == nil)
        #expect(ReleaseVersion("v1.0.0-beta.1") == nil)
        #expect(ReleaseVersion("1.0") == nil)
    }

    @Test func parsesNewerStableReleaseAndValidatesAssetURL() throws {
        let json = """
        {
          "tag_name": "v0.1.1",
          "draft": false,
          "prerelease": false,
          "html_url": "https://github.com/nocmk2/agy-proxy/releases/tag/v0.1.1",
          "body": "Added on-demand update checker.",
          "assets": [
            {
              "name": "AGY-Proxy-0.1.1-universal.dmg",
              "browser_download_url": "https://github.com/nocmk2/agy-proxy/releases/download/v0.1.1/AGY-Proxy-0.1.1-universal.dmg"
            }
          ]
        }
        """
        let result = try UpdateChecker.parse(data: Data(json.utf8), currentVersion: "0.1.0")
        #expect(result.isUpdateAvailable)
        #expect(result.currentVersion == "0.1.0")
        #expect(result.latestVersion == "0.1.1")
        #expect(result.downloadURL?.absoluteString == "https://github.com/nocmk2/agy-proxy/releases/download/v0.1.1/AGY-Proxy-0.1.1-universal.dmg")
    }

    @Test func ignoresUntrustedAssetURLsAndRejectsPrereleases() throws {
        let untrustedAsset = """
        {
          "tag_name": "v0.2.0",
          "draft": false,
          "prerelease": false,
          "html_url": "https://github.com/nocmk2/agy-proxy/releases/tag/v0.2.0",
          "body": "",
          "assets": [
            {
              "name": "AGY-Proxy-0.2.0-universal.dmg",
              "browser_download_url": "https://evil.example.com/AGY-Proxy-0.2.0-universal.dmg"
            }
          ]
        }
        """
        let parsed = try UpdateChecker.parse(data: Data(untrustedAsset.utf8), currentVersion: "0.1.0")
        #expect(parsed.isUpdateAvailable)
        #expect(parsed.downloadURL == nil)

        let prerelease = """
        {
          "tag_name": "v0.2.0",
          "draft": false,
          "prerelease": true,
          "html_url": "https://github.com/nocmk2/agy-proxy/releases/tag/v0.2.0",
          "assets": []
        }
        """
        #expect(throws: UpdateCheckError.self) {
            _ = try UpdateChecker.parse(data: Data(prerelease.utf8), currentVersion: "0.1.0")
        }
    }
}
