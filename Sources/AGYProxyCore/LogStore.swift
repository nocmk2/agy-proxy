import Foundation

public enum LogStore {
    public static let defaultMaxBytes = 512 * 1024
    public static let defaultKeepBytes = 256 * 1024

    public static func append(
        _ message: String,
        to logURL: URL,
        maxBytes: Int = defaultMaxBytes,
        keepBytes: Int = defaultKeepBytes
    ) {
        let fm = FileManager.default
        let dir = logURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let timestamp = formatTimestamp(Date())
        let normalized = message
            .split(whereSeparator: \.isNewline)
            .map { "[\(timestamp)] \($0)" }
            .joined(separator: "\n") + "\n"

        guard let payload = normalized.data(using: .utf8) else { return }

        if !fm.fileExists(atPath: logURL.path) {
            fm.createFile(atPath: logURL.path, contents: payload)
            return
        }

        if let attrs = try? fm.attributesOfItem(atPath: logURL.path),
           let fileSize = attrs[.size] as? Int,
           fileSize > maxBytes,
           let existing = try? Data(contentsOf: logURL)
        {
            let sliceStart = max(0, existing.count - min(keepBytes, existing.count))
            var trimmed = existing.subdata(in: sliceStart..<existing.count)
            if let newlineIdx = trimmed.firstIndex(of: 0x0A), newlineIdx + 1 < trimmed.count {
                trimmed = trimmed.subdata(in: (newlineIdx + 1)..<trimmed.count)
            }
            var rotated = trimmed
            rotated.append(payload)
            try? rotated.write(to: logURL, options: .atomic)
            return
        }

        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: payload)
        }
    }

    private static func formatTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withFullDate, .withTime, .withSpaceBetweenDateAndTime, .withColonSeparatorInTime]
        return formatter.string(from: date)
    }
}
