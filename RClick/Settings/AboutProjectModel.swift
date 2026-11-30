import AppKit
import Combine

/// 关于页的 GitHub 星数、仓库和反馈入口。
@MainActor
final class AboutProjectModel: ObservableObject {
    @Published private(set) var starCount: Int?

    private let repositoryURL = URL(string: "https://github.com/wflixu/RClick")!
    private let starsURL = URL(string: "https://api.github.com/repos/wflixu/RClick")!

    private enum StarCache {
        static let count = "githubStarCount"
        static let fetchedAt = "githubStarCountFetchedAt"
        static let lifetime: TimeInterval = 24 * 60 * 60
    }

    /// 优先用 24 小时内的缓存。请求失败时保留旧数字；从未成功过就保持空白。
    func loadStarCount() async {
        let defaults = UserDefaults.group
        let cachedAt = defaults.object(forKey: StarCache.fetchedAt) as? Date
        let cached = defaults.object(forKey: StarCache.count) as? Int

        if let cachedAt, let cached, Date().timeIntervalSince(cachedAt) < StarCache.lifetime {
            starCount = cached
            return
        }

        if let fresh = try? await fetchStarCount() {
            starCount = fresh
            defaults.set(fresh, forKey: StarCache.count)
            defaults.set(Date(), forKey: StarCache.fetchedAt)
        } else if let cached {
            starCount = cached
        }
    }

    func openRepositoryPage() {
        NSWorkspace.shared.open(repositoryURL)
    }

    func openIssuesPage() {
        NSWorkspace.shared.open(repositoryURL.appending(path: "issues"))
    }

    private func fetchStarCount() async throws -> Int {
        var request = URLRequest(url: starsURL)
        request.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        struct Repository: Decodable {
            let stargazersCount: Int
            enum CodingKeys: String, CodingKey { case stargazersCount = "stargazers_count" }
        }
        return try JSONDecoder().decode(Repository.self, from: data).stargazersCount
    }
}
