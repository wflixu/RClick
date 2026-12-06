import Foundation
import Testing

@testable import RClick

@MainActor
struct UpdateCheckTests {
    private func checker(repo: String = "RClick") -> GitHubReleaseChecker {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseProtocol.self]
        return GitHubReleaseChecker(owner: "example", repo: repo, session: URLSession(configuration: configuration))
    }

    @Test func findsTheStableReleaseEvenWhenTheRESTAPIIsRateLimited() async {
        let result = await checker().checkForUpdate(currentVersion: "2.3.2")
        guard case .updateAvailable(let release) = result else {
            Issue.record("Expected an update from the public release page")
            return
        }
        #expect(release.version == "2.3.4")
        #expect(release.pageURL.absoluteString == "https://github.com/example/RClick/releases/tag/v2.3.4")
        #expect(release.packageURL.absoluteString == "https://github.com/example/RClick/releases/download/v2.3.4/RClick-v2.3.4.app.zip")
    }

    @Test func recognizesTheCurrentVersion() async {
        guard case .upToDate = await checker().checkForUpdate(currentVersion: "2.3.4") else {
            Issue.record("Expected the installed version to be up to date")
            return
        }
    }

    @Test(arguments: ["invalid-tag", "invalid-response"])
    func rejectsInvalidReleaseMetadata(repo: String) async {
        guard case .failed = await checker(repo: repo).checkForUpdate(currentVersion: "2.3.2") else {
            Issue.record("Expected the invalid metadata to fail the update check")
            return
        }
    }

    @Test func reportsPublicPageHTTPErrors() async {
        guard case .failed(let message) = await checker(repo: "missing").checkForUpdate(currentVersion: "2.3.2") else {
            Issue.record("Expected a missing release page to fail the update check")
            return
        }
        #expect(message == String(format: AppLocalization.localized("GitHub returned HTTP %lld."), 404))
    }

    @Test func manualUpdateUsesTheInstallationChannel() {
        let repository = URL(string: "https://github.com/example/project")!
        let store = UpdateManager.UpdateChannel.appStore
        let github = UpdateManager.UpdateChannel.github(repository)

        #expect(store.manualUpdateURL.scheme == "macappstore")
        #expect(github.manualUpdateURL.absoluteString == "https://github.com/example/project/releases")
    }
}

private final class ReleaseProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        if url.host == "api.github.com" {
            respond(403, body: "", headers: ["X-RateLimit-Remaining": "0"], url: url)
            return
        }

        guard url.host == "github.com", request.value(forHTTPHeaderField: "Accept") == "application/json" else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }

        switch url.path {
        case "/example/RClick/releases/latest": respond(200, body: #"{"tag_name":"v2.3.4"}"#, url: url)
        case "/example/invalid-tag/releases/latest": respond(200, body: #"{"tag_name":"v2.3.4-preview"}"#, url: url)
        case "/example/invalid-response/releases/latest": respond(200, body: "<html></html>", url: url)
        default: respond(404, body: "", url: url)
        }
    }

    override func stopLoading() {}

    private func respond(_ status: Int, body: String, headers: [String: String] = [:], url: URL) {
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
