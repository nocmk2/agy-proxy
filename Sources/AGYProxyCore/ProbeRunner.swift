import Foundation

public struct ProbeEntry: Equatable, Sendable {
    public let label: String
    public let url: String
    public let succeeded: Bool
    public let detail: String

    public init(label: String, url: String, succeeded: Bool, detail: String) {
        self.label = label
        self.url = url
        self.succeeded = succeeded
        self.detail = detail
    }
}

public struct ProbeReport: Equatable, Sendable {
    public let entries: [ProbeEntry]

    public var allSucceeded: Bool {
        !entries.isEmpty && entries.allSatisfy(\.succeeded)
    }

    public var summaryText: String {
        entries.map { entry in
            let icon = entry.succeeded ? "✓" : "✕"
            return "\(icon) \(entry.label) (\(entry.url)): \(entry.detail)"
        }.joined(separator: "\n")
    }
}

public enum ProbeRunner {
    @concurrent
    public static func run(config: ProxyConfig, bypass: BypassRules) async -> ProbeReport {
        var entries: [ProbeEntry] = []

        let env = ProcessInspector.launchEnvironment(
            proxyURL: config.activeProxyURL,
            noProxy: bypass.noProxyValue
        )

        let portOpen = CommandRunner.isTCPPortOpen(
            host: config.activeProxyHost,
            port: config.activeProxyPort,
            timeoutMilliseconds: 800
        )
        if !portOpen {
            return ProbeReport(entries: [
                ProbeEntry(
                    label: "Proxy Endpoint",
                    url: config.activeDisplayAddress,
                    succeeded: false,
                    detail: "TCP port not reachable"
                )
            ])
        }

        let extURL = config.probeExternalURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extURL.isEmpty {
            entries.append(probeHTTP(label: "Proxied External", url: extURL, env: env, timeoutSeconds: 8))
        }

        let directURL = config.probeDirectURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !directURL.isEmpty {
            entries.append(probeHTTP(label: "Direct Bypass (NO_PROXY)", url: directURL, env: env, timeoutSeconds: 6))
        }

        if entries.isEmpty {
            entries.append(
                ProbeEntry(
                    label: "Proxy Endpoint",
                    url: config.activeDisplayAddress,
                    succeeded: true,
                    detail: "TCP port reachable"
                )
            )
        }

        return ProbeReport(entries: entries)
    }

    private static func probeHTTP(
        label: String,
        url: String,
        env: [String: String],
        timeoutSeconds: Int
    ) -> ProbeEntry {
        let res = CommandRunner.runSync(
            "/usr/bin/curl",
            arguments: [
                "-sS",
                "-o", "/dev/null",
                "-w", "%{http_code}",
                "--max-time", String(timeoutSeconds),
                url,
            ],
            environment: env
        )

        if res.status == 0, let code = Int(res.output), (200...499).contains(code) {
            return ProbeEntry(label: label, url: url, succeeded: true, detail: "HTTP \(code)")
        }
        let message = res.output.isEmpty ? "curl exit \(res.status)" : res.output
        return ProbeEntry(label: label, url: url, succeeded: false, detail: message)
    }
}
