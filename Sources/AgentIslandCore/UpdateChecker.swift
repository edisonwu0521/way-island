import Foundation

public enum UpdateCheckOutcome: Equatable, Sendable {
    case updateAvailable(latestTag: String, releaseURL: URL)
    case upToDate(currentVersion: String)
    case unavailable
}

/// Manual-only GitHub Releases version check.
/// Never polls in the background and never uploads any local workspace or telemetry data.
public enum UpdateChecker {
    public static let releasesPageURL = URL(string: "https://github.com/edisonwu0521/agent-island/releases")!
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/edisonwu0521/agent-island/releases/latest")!
    private static let allowedReleaseURLPrefix = "https://github.com/edisonwu0521/agent-island/"

    public static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let cand = parseVersion(candidate)
        let curr = parseVersion(current)
        let maxCount = max(cand.numbers.count, curr.numbers.count)
        for idx in 0..<maxCount {
            let a = idx < cand.numbers.count ? cand.numbers[idx] : 0
            let b = idx < curr.numbers.count ? curr.numbers[idx] : 0
            if a != b {
                return a > b
            }
        }
        if cand.isPrerelease != curr.isPrerelease {
            return !cand.isPrerelease && curr.isPrerelease
        }
        return false
    }

    private static func parseVersion(_ raw: String) -> (numbers: [Int], isPrerelease: Bool) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        let parts = s.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numericPart = String(parts[0])
        let isPre = parts.count > 1 && !parts[1].isEmpty
        let nums = numericPart.split(separator: ".").map { Int($0) ?? 0 }
        return (nums.isEmpty ? [0] : nums, isPre)
    }

    public static func checkLatestRelease(
        currentVersion: String,
        completion: @escaping @Sendable (UpdateCheckOutcome) -> Void
    ) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config)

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
                  let tagName = json["tag_name"] as? String,
                  !tagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                DispatchQueue.main.async {
                    completion(.unavailable)
                }
                return
            }

            let targetURL: URL
            if let html = json["html_url"] as? String,
               html.hasPrefix(allowedReleaseURLPrefix),
               let parsed = URL(string: html) {
                targetURL = parsed
            } else {
                targetURL = releasesPageURL
            }

            let outcome: UpdateCheckOutcome = isNewerVersion(tagName, than: currentVersion)
                ? .updateAvailable(latestTag: tagName, releaseURL: targetURL)
                : .upToDate(currentVersion: currentVersion)
            DispatchQueue.main.async {
                completion(outcome)
            }
        }.resume()
    }
}
