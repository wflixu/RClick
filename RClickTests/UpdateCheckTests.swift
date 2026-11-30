import Foundation
import Testing

@testable import RClick

@MainActor
struct UpdateCheckTests {
    private func releaseError(
        status: Int,
        headers: [String: String] = [:],
        body: String = ""
    ) throws -> GitHubReleaseChecker.ReleaseRequestError {
        let url = URL(string: "https://api.github.com/repos/example/project/releases/latest")!
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ))
        return GitHubReleaseChecker.ReleaseRequestError(response: response, body: Data(body.utf8))
    }

    @Test func recognizesGitHubRateLimits() throws {
        #expect(try releaseError(status: 429) == .rateLimited)
        #expect(try releaseError(status: 403, headers: ["X-RateLimit-Remaining": "0"]) == .rateLimited)
        #expect(try releaseError(status: 403, headers: [
            "X-RateLimit-Remaining": "50",
            "Retry-After": "60",
        ]) == .rateLimited)
        #expect(try releaseError(
            status: 403,
            body: #"{"message":"You have exceeded a secondary rate limit. Please wait a few minutes before you try again."}"#
        ) == .rateLimited)
    }

    @Test func keepsOrdinaryHTTPErrors() throws {
        #expect(try releaseError(
            status: 403,
            body: #"{"message":"Resource not accessible by integration"}"#
        ) == .httpStatus(403))
        #expect(try releaseError(status: 403, body: "<html>Forbidden</html>") == .httpStatus(403))
        #expect(try releaseError(status: 404) == .httpStatus(404))
    }

    @Test func manualUpdateUsesTheInstallationChannel() {
        let repository = URL(string: "https://github.com/example/project")!
        let store = UpdateManager.UpdateChannel.appStore
        let github = UpdateManager.UpdateChannel.github(repository)

        #expect(store.manualUpdateURL.scheme == "macappstore")
        #expect(github.manualUpdateURL.absoluteString == "https://github.com/example/project/releases")
    }
}
