import Foundation

public struct ReleaseVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public var description: String {
        "\(major).\(minor).\(patch)"
    }

    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("v") ? String(trimmed.dropFirst()) : trimmed
        let parts = stripped.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }

        var nums: [Int] = []
        nums.reserveCapacity(3)
        for part in parts {
            guard !part.isEmpty,
                  part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  part.count == 1 || !part.hasPrefix("0"),
                  let val = Int(part)
            else { return nil }
            nums.append(val)
        }
        self.major = nums[0]
        self.minor = nums[1]
        self.patch = nums[2]
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

public struct UpdateCheckResult: Equatable, Sendable {
    public let currentVersion: String
    public let latestVersion: String
    public let isUpdateAvailable: Bool
    public let releaseURL: URL
    public let downloadURL: URL?
    public let releaseNotes: String

    public init(
        currentVersion: String,
        latestVersion: String,
        isUpdateAvailable: Bool,
        releaseURL: URL,
        downloadURL: URL?,
        releaseNotes: String
    ) {
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.isUpdateAvailable = isUpdateAvailable
        self.releaseURL = releaseURL
        self.downloadURL = downloadURL
        self.releaseNotes = releaseNotes
    }
}

public enum UpdateCheckError: LocalizedError, Equatable, Sendable {
    case invalidVersion(String)
    case invalidResponse(String)
    case networkFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidVersion(let v):
            "Invalid version format: \(v)"
        case .invalidResponse(let msg):
            "Unable to parse GitHub release response: \(msg)"
        case .networkFailed(let msg):
            "Failed to check GitHub Releases: \(msg)"
        }
    }
}

public enum UpdateChecker {
    public static let repositoryURL = "https://github.com/nocmk2/agy-proxy"
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/nocmk2/agy-proxy/releases/latest")!

    private struct GitHubAsset: Decodable {
        let name: String
        let browser_download_url: String
    }

    private struct GitHubReleasePayload: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let html_url: String
        let body: String?
        let assets: [GitHubAsset]?
    }

    public static func parse(data: Data, currentVersion: String) throws -> UpdateCheckResult {
        guard let installed = ReleaseVersion(currentVersion) else {
            throw UpdateCheckError.invalidVersion(currentVersion)
        }

        let payload: GitHubReleasePayload
        do {
            payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        } catch {
            throw UpdateCheckError.invalidResponse(error.localizedDescription)
        }

        guard !payload.draft, !payload.prerelease else {
            throw UpdateCheckError.invalidResponse("Latest release is a draft or prerelease.")
        }
        guard let latest = ReleaseVersion(payload.tag_name) else {
            throw UpdateCheckError.invalidVersion(payload.tag_name)
        }

        let expectedReleaseURL = "\(repositoryURL)/releases/tag/\(payload.tag_name)"
        guard payload.html_url == expectedReleaseURL,
              let releaseURL = URL(string: payload.html_url)
        else {
            throw UpdateCheckError.invalidResponse("Unexpected release URL.")
        }

        let expectedAssetName = "AGY-Proxy-\(latest.description)-universal.dmg"
        let expectedDownloadURL = "\(repositoryURL)/releases/download/\(payload.tag_name)/\(expectedAssetName)"
        let matchedDownloadURL: URL? = payload.assets?
            .first(where: { $0.name == expectedAssetName && $0.browser_download_url == expectedDownloadURL })
            .flatMap { URL(string: $0.browser_download_url) }

        return UpdateCheckResult(
            currentVersion: installed.description,
            latestVersion: latest.description,
            isUpdateAvailable: latest > installed,
            releaseURL: releaseURL,
            downloadURL: matchedDownloadURL,
            releaseNotes: (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    @concurrent
    public static func checkLatest(
        currentVersion: String,
        proxyConfig: ProxyConfig? = nil,
        bypass: BypassRules = .default
    ) async throws -> UpdateCheckResult {
        var env: [String: String]?
        if let proxyConfig,
           CommandRunner.isTCPPortOpen(host: proxyConfig.activeProxyHost, port: proxyConfig.activeProxyPort, timeoutMilliseconds: 500)
        {
            env = ProcessInspector.launchEnvironment(
                proxyURL: proxyConfig.activeProxyURL,
                noProxy: bypass.noProxyValue
            )
        }

        let res = CommandRunner.runSync(
            "/usr/bin/curl",
            arguments: [
                "-fsSL",
                "--max-time", "12",
                "-H", "Accept: application/vnd.github+json",
                "-H", "User-Agent: AGY-Proxy/\(currentVersion)",
                "-H", "Cache-Control: no-cache",
                latestReleaseAPI.absoluteString,
            ],
            environment: env
        )

        guard res.status == 0, let data = res.output.data(using: .utf8), !data.isEmpty else {
            throw UpdateCheckError.networkFailed(res.output.isEmpty ? "curl exit \(res.status)" : res.output)
        }
        return try parse(data: data, currentVersion: currentVersion)
    }
}
