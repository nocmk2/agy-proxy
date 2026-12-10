import Foundation

public struct BypassRules: Equatable, Sendable {
    public var entries: [String]

    public static let defaultEntries: [String] = [
        "localhost",
        "127.0.0.1",
        "::1",
        "10.0.0.0/8",
        "172.16.0.0/12",
        "192.168.0.0/16",
        "100.64.0.0/10",
        "169.254.0.0/16",
        ".local",
        ".internal",
        ".ts.net",
    ]

    public static let `default` = BypassRules(entries: defaultEntries)

    public init(entries: [String]) {
        self.entries = Self.normalize(entries)
    }

    public static func parse(text: String) -> BypassRules {
        var collected: [String] = []
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let withoutComment = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            for token in withoutComment.split(separator: ",") {
                let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    collected.append(trimmed)
                }
            }
        }
        if collected.isEmpty {
            return BypassRules(entries: ["localhost", "127.0.0.1", "::1"])
        }
        return BypassRules(entries: collected)
    }

    public func merged(with header: String?) -> BypassRules {
        guard let header, !header.isEmpty else { return self }
        let extra = header
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return BypassRules(entries: entries + extra)
    }

    /// Standard comma-separated value for NO_PROXY / no_proxy.
    public var noProxyValue: String {
        entries.joined(separator: ",")
    }

    /// Chromium / Electron `--proxy-bypass-list` semicolon-separated format.
    /// IPv6 literals are bracketed (`[::1]`), and leading-dot domains like `.example.com`
    /// expand to `*.example.com;example.com` so both subdomains and apex match.
    public var chromiumBypassList: String {
        var seen: Set<String> = []
        var result: [String] = []

        func appendUnique(_ token: String) {
            if seen.insert(token).inserted {
                result.append(token)
            }
        }

        for entry in entries {
            if entry == "::1" {
                appendUnique("[::1]")
            } else if entry.contains(":"), !entry.hasPrefix("["), !entry.contains("/") {
                appendUnique("[\(entry)]")
            } else if entry.hasPrefix(".") {
                let bare = String(entry.dropFirst())
                guard !bare.isEmpty else { continue }
                appendUnique("*.\(bare)")
                if bare.contains(".") {
                    appendUnique(bare)
                }
            } else {
                appendUnique(entry)
            }
        }

        return result.joined(separator: ";")
    }

    public var serializedListFile: String {
        var lines = [
            "# Shared NO_PROXY / Chromium --proxy-bypass-list for AGY Proxy and agy CLI.",
            "# One entry per line; blank lines and '#' comments are ignored.",
            "# Leading-dot entries (e.g. .corp.example.com) bypass both apex and subdomains.",
            "",
        ]
        lines.append(contentsOf: entries)
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func normalize(_ raw: [String]) -> [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for item in raw {
            let cleaned = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            if seen.insert(cleaned).inserted {
                ordered.append(cleaned)
            }
        }
        return ordered
    }
}
