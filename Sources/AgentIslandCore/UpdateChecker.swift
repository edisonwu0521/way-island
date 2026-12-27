import Foundation

public enum UpdateCheckOutcome: Equatable, Sendable {
    case updateAvailable(latestTag: String, releaseURL: URL)
    case upToDate(currentVersion: String)
    case unavailable
}

/// Strict SemVer 2.0 representation for safe release-tag comparisons.
public struct SemanticVersion: Equatable, Comparable, Sendable {
    public enum PrereleaseID: Equatable, Comparable, Sendable {
        case numeric(Int)
        case alphanumeric(String)

        public static func < (lhs: PrereleaseID, rhs: PrereleaseID) -> Bool {
            switch (lhs, rhs) {
            case (.numeric(let a), .numeric(let b)):
                return a < b
            case (.numeric, .alphanumeric):
                return true
            case (.alphanumeric, .numeric):
                return false
            case (.alphanumeric(let a), .alphanumeric(let b)):
                return a < b
            }
        }
    }

    public let core: [Int]
    public let prerelease: [PrereleaseID]

    public static func parse(_ raw: String) -> SemanticVersion? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        // Strip SemVer build metadata (`+...`) BEFORE splitting prerelease (`-...`).
        let withoutBuild = s.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        let mainAndPre = String(withoutBuild[0])
        if mainAndPre.isEmpty { return nil }

        let parts = mainAndPre.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let coreStr = String(parts[0])
        let coreSegments = coreStr.split(separator: ".", omittingEmptySubsequences: false)
        guard !coreSegments.isEmpty, coreSegments.count <= 4 else { return nil }

        var nums: [Int] = []
        nums.reserveCapacity(coreSegments.count)
        for seg in coreSegments {
            guard !seg.isEmpty, seg.allSatisfy({ $0.isASCII && $0.isNumber }), let val = Int(seg) else {
                return nil
            }
            nums.append(val)
        }

        var preIDs: [PrereleaseID] = []
        if parts.count > 1 {
            let preStr = String(parts[1])
            guard !preStr.isEmpty else { return nil }
            for rawId in preStr.split(separator: ".", omittingEmptySubsequences: false) {
                guard !rawId.isEmpty else { return nil }
                let idStr = String(rawId)
                guard idStr.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }) else {
                    return nil
                }
                if idStr.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(idStr) {
                    preIDs.append(.numeric(n))
                } else {
                    preIDs.append(.alphanumeric(idStr))
                }
            }
        }
        return SemanticVersion(core: nums, prerelease: preIDs)
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let maxCount = max(lhs.core.count, rhs.core.count)
        for idx in 0..<maxCount {
            let a = idx < lhs.core.count ? lhs.core[idx] : 0
            let b = idx < rhs.core.count ? rhs.core[idx] : 0
            if a != b { return a < b }
        }
        // Release version > prerelease version when cores match.
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return false }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }

        let minPre = min(lhs.prerelease.count, rhs.prerelease.count)
        for idx in 0..<minPre {
            if lhs.prerelease[idx] != rhs.prerelease[idx] {
                return lhs.prerelease[idx] < rhs.prerelease[idx]
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

private final class GitHubRedirectPinningDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private static let allowedHosts: Set<String> = ["api.github.com", "github.com"]

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              Self.allowedHosts.contains(host) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

/// Manual-only GitHub Releases version check.
/// Never polls in the background and never uploads any local workspace or telemetry data.
public enum UpdateChecker {
    public static let releasesPageURL = URL(string: "https://github.com/edisonwu0521/agent-island/releases")!
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/edisonwu0521/agent-island/releases/latest")!
    private static let allowedReleaseURLPrefix = "https://github.com/edisonwu0521/agent-island/releases"

    /// Strictly compares two SemVer tags. Returns `false` if either tag is invalid.
    public static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        guard let cand = SemanticVersion.parse(candidate),
              let curr = SemanticVersion.parse(current) else {
            return false
        }
        return cand > curr
    }

    public static func checkLatestRelease(
        currentVersion: String,
        completion: @escaping @Sendable (UpdateCheckOutcome) -> Void
    ) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 10
        let delegate = GitHubRedirectPinningDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)

        var request = URLRequest(url: latestReleaseAPIURL)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AgentIsland/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: request) { data, response, error in
            defer { session.finishTasksAndInvalidate() }
            guard error == nil,
                  let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tagName = json["tag_name"] as? String else {
                DispatchQueue.main.async {
                    completion(.unavailable)
                }
                return
            }
            let trimmedTag = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard SemanticVersion.parse(trimmedTag) != nil,
                  SemanticVersion.parse(currentVersion) != nil else {
                DispatchQueue.main.async {
                    completion(.unavailable)
                }
                return
            }

            let targetURL: URL
            if let html = json["html_url"] as? String,
               html.hasPrefix(allowedReleaseURLPrefix),
               let parsed = URL(string: html),
               parsed.scheme?.lowercased() == "https",
               parsed.host?.lowercased() == "github.com" {
                targetURL = parsed
            } else {
                targetURL = releasesPageURL
            }

            let outcome: UpdateCheckOutcome = isNewerVersion(trimmedTag, than: currentVersion)
                ? .updateAvailable(latestTag: trimmedTag, releaseURL: targetURL)
                : .upToDate(currentVersion: currentVersion)
            DispatchQueue.main.async {
                completion(outcome)
            }
        }.resume()
    }
}
