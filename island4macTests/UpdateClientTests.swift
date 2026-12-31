import CryptoKit
import Foundation
import XCTest
@testable import island4mac

// MARK: - Deterministic URLProtocol Mock

private nonisolated final class MockUpdateURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]

    static func register(host: String, handler: @escaping Handler) {
        lock.lock()
        handlers[host] = handler
        lock.unlock()
    }

    static func unregister(host: String) {
        lock.lock()
        handlers.removeValue(forKey: host)
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        lock.lock()
        let matched = handlers[host] != nil
        lock.unlock()
        return matched
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let host = request.url?.host else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.lock.lock()
        let handler = Self.handlers[host]
        Self.lock.unlock()
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - Tests

final class UpdateClientTests: XCTestCase {

    private func makeMockSession(host: String, handler: @escaping MockUpdateURLProtocol.Handler) -> URLSession {
        MockUpdateURLProtocol.register(host: host, handler: handler)
        addTeardownBlock { MockUpdateURLProtocol.unregister(host: host) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockUpdateURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testVersionsCompareByNumber() {
        XCTAssertTrue(Version.isVersion("1.10.0", newerThan: "1.9.3"))
        XCTAssertTrue(Version.isVersion("v1.2.0", newerThan: "1.1.9"))
        XCTAssertTrue(Version.isVersion("2", newerThan: "1.99"))
        XCTAssertFalse(Version.isVersion("1.2", newerThan: "1.2.0"))
        // Never offer a downgrade, or something that isn't a version
        XCTAssertFalse(Version.isVersion("1.1.0", newerThan: "1.2.0"))
        XCTAssertFalse(Version.isVersion("1.3.0-beta", newerThan: "1.2.0"))
        XCTAssertFalse(Version.isVersion("1.3.0", newerThan: "dev"))
    }

    func testAReleaseReadsFromGitHubsAnswer() throws {
        let json = #"""
        {"tag_name":"v1.2.0","html_url":"https://github.com/pixelpsyche/island4mac/releases/tag/v1.2.0","assets":[
          {"name":"notes.txt","browser_download_url":"https://github.com/pixelpsyche/island4mac/releases/download/v1.2.0/notes.txt"},
          {"name":"island4mac.dmg","browser_download_url":"https://github.com/pixelpsyche/island4mac/releases/download/v1.2.0/island4mac.dmg"}]}
        """#
        XCTAssertEqual(try UpdateClient.release(from: Data(json.utf8)), UpdateClient.Release(
            version: "1.2.0",
            download: URL(string: "https://github.com/pixelpsyche/island4mac/releases/download/v1.2.0/island4mac.dmg")!,
            page: URL(string: "https://github.com/pixelpsyche/island4mac/releases/tag/v1.2.0")!))
    }

    func testAReleasePrefersVersionedDMGWithChecksumAndNotes() throws {
        let json = #"""
        {
          "tag_name": "v2.1.0",
          "html_url": "https://github.com/pixelpsyche/island4mac/releases/tag/v2.1.0",
          "body": "  - Auto-updates from GitHub Releases\n- Faster startup  ",
          "published_at": "2026-12-31T14:00:00Z",
          "draft": false,
          "prerelease": false,
          "assets": [
            {"name": "island4mac.dmg", "browser_download_url": "https://github.com/pixelpsyche/island4mac/releases/download/v2.1.0/island4mac.dmg"},
            {"name": "island4mac-2.1.0.dmg", "browser_download_url": "https://github.com/pixelpsyche/island4mac/releases/download/v2.1.0/island4mac-2.1.0.dmg"},
            {"name": "island4mac-2.1.0.dmg.sha256", "browser_download_url": "https://github.com/pixelpsyche/island4mac/releases/download/v2.1.0/island4mac-2.1.0.dmg.sha256"}
          ]
        }
        """#
        let parsed = try XCTUnwrap(try UpdateClient.release(from: Data(json.utf8)))
        XCTAssertEqual(parsed.version, "2.1.0")
        XCTAssertEqual(parsed.download.lastPathComponent, "island4mac-2.1.0.dmg")
        XCTAssertEqual(parsed.checksumURL?.lastPathComponent, "island4mac-2.1.0.dmg.sha256")
        XCTAssertEqual(parsed.notes, "- Auto-updates from GitHub Releases\n- Faster startup")
        XCTAssertNotNil(parsed.publishedAt)
    }

    func testDraftAndPrereleaseAreIgnored() throws {
        let draft = #"{"tag_name":"v2.2.0","html_url":"https://github.com/x/y","draft":true,"assets":[{"name":"a.dmg","browser_download_url":"https://example.com/a.dmg"}]}"#
        let pre = #"{"tag_name":"v2.2.0","html_url":"https://github.com/x/y","prerelease":true,"assets":[{"name":"a.dmg","browser_download_url":"https://example.com/a.dmg"}]}"#
        XCTAssertNil(try UpdateClient.release(from: Data(draft.utf8)))
        XCTAssertNil(try UpdateClient.release(from: Data(pre.utf8)))
    }

    func testAReleaseWithoutAnHTTPSDMGIsNone() throws {
        let noDMG = #"{"tag_name":"v1.2.0","html_url":"https://github.com/x/y","assets":[]}"#
        XCTAssertNil(try UpdateClient.release(from: Data(noDMG.utf8)))
        let http = #"{"tag_name":"v1.2.0","html_url":"https://github.com/x/y","assets":[{"name":"a.dmg","browser_download_url":"http://example.com/a.dmg"}]}"#
        XCTAssertNil(try UpdateClient.release(from: Data(http.utf8)))
    }

    func testSHA256ParsingAndFileHashing() throws {
        let digest = String(repeating: "a1b2c3d4", count: 8)
        let other = String(repeating: "00112233", count: 8)
        let multi = """
        \(other)  other.dmg
        \(digest.uppercased())  island4mac-2.1.0.dmg
        """
        XCTAssertEqual(UpdateClient.parseSHA256(from: multi, expectedFileName: "island4mac-2.1.0.dmg"), digest)
        XCTAssertEqual(UpdateClient.parseSHA256(from: "  \(digest)  \n"), digest)
        XCTAssertNil(UpdateClient.parseSHA256(from: "not-a-valid-hash"))

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("update-sha-\(UUID().uuidString).bin")
        addTeardownBlock { try? FileManager.default.removeItem(at: temp) }
        let bytes = Data("island4mac auto update test payload".utf8)
        try bytes.write(to: temp)
        let expected = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(try UpdateClient.sha256Hex(of: temp), expected)
    }

    func testPreflightRejectsTranslocation() {
        let translocated = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/island4mac.app")
        XCTAssertThrowsError(try UpdateClient.preflightInstall(over: translocated)) { error in
            XCTAssertEqual(error as? UpdateClient.UpdateError, .translocated)
        }
    }

    func testConditionalETagAndRateLimitHandling() async throws {
        let host = "mock-\(UUID().uuidString.lowercased()).example.test"
        let url = URL(string: "https://\(host)/releases/latest")!
        let payload = Data(#"""
        {"tag_name":"v2.1.0","html_url":"https://github.com/pixelpsyche/island4mac/releases/tag/v2.1.0","assets":[
          {"name":"island4mac-2.1.0.dmg","browser_download_url":"https://github.com/pixelpsyche/island4mac/releases/download/v2.1.0/island4mac-2.1.0.dmg"}]}
        """#.utf8)

        let session = makeMockSession(host: host) { request in
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"etag-210\"" {
                return (HTTPURLResponse(url: url, statusCode: 304, httpVersion: nil, headerFields: ["ETag": "\"etag-210\""])!, Data())
            }
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"rate-limit\"" {
                return (HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: ["X-RateLimit-Remaining": "0"])!, Data())
            }
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"etag-210\""])!, payload)
        }

        let client = UpdateClient(latestRelease: url, session: session)
        let first = try await client.checkForUpdate(currentVersion: "2.0.0")
        guard case .updateAvailable(let release, let etag) = first else {
            return XCTFail("expected updateAvailable, got \(first)")
        }
        XCTAssertEqual(release.version, "2.1.0")
        XCTAssertEqual(etag, "\"etag-210\"")

        let cached = try await client.checkForUpdate(currentVersion: "2.1.0", etag: "\"etag-210\"")
        XCTAssertEqual(cached, .notModified)

        do {
            _ = try await client.checkForUpdate(currentVersion: "2.0.0", etag: "\"rate-limit\"")
            XCTFail("expected rateLimited")
        } catch let error as UpdateClient.UpdateError {
            XCTAssertEqual(error, .rateLimited(resetAt: nil))
        }
    }

    func testInstallFailsFastOnSHA256MismatchBeforeMounting() async throws {
        let host = "mock-dl-\(UUID().uuidString.lowercased()).example.test"
        let dmgURL = URL(string: "https://\(host)/island4mac-2.1.0.dmg")!
        let shaURL = URL(string: "https://\(host)/island4mac-2.1.0.dmg.sha256")!
        let badDigest = String(repeating: "0", count: 64)

        let session = makeMockSession(host: host) { request in
            if request.url == dmgURL {
                return (HTTPURLResponse(url: dmgURL, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("corrupted-dmg-bytes".utf8))
            }
            return (HTTPURLResponse(url: shaURL, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("\(badDigest)  island4mac-2.1.0.dmg\n".utf8))
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("update-target-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let fakeApp = folder.appendingPathComponent("island4mac.app")

        let client = UpdateClient(latestRelease: dmgURL, session: session)
        let release = UpdateClient.Release(
            version: "2.1.0",
            download: dmgURL,
            page: URL(string: "https://github.com/pixelpsyche/island4mac/releases/tag/v2.1.0")!,
            checksumURL: shaURL
        )

        do {
            try await client.install(release, over: fakeApp)
            XCTFail("expected checksumMismatch")
        } catch let error as UpdateClient.UpdateError {
            if case .checksumMismatch(let expected, _) = error {
                XCTAssertEqual(expected, badDigest)
            } else {
                XCTFail("unexpected UpdateError: \(error)")
            }
        }
    }

    @MainActor
    func testUpdateStoreDiscoverySkipAndManualOverride() async throws {
        let host = "mock-store-\(UUID().uuidString.lowercased()).example.test"
        let url = URL(string: "https://\(host)/releases/latest")!
        let payload = Data(#"""
        {"tag_name":"v2.1.0","html_url":"https://github.com/pixelpsyche/island4mac/releases/tag/v2.1.0","assets":[
          {"name":"island4mac-2.1.0.dmg","browser_download_url":"https://github.com/pixelpsyche/island4mac/releases/download/v2.1.0/island4mac-2.1.0.dmg"}]}
        """#.utf8)

        let session = makeMockSession(host: host) { _ in
            (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"e210\""])!, payload)
        }

        let suite = "UpdateStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }

        var prompted: [String] = []
        let store = UpdateStore(
            client: UpdateClient(latestRelease: url, session: session),
            currentVersionProvider: { "2.0.0" },
            appBundleURLProvider: { FileManager.default.temporaryDirectory.appendingPathComponent("island4mac.app") },
            defaults: defaults,
            isDebugBuild: false,
            relaunchHandler: { _ in },
            terminateHandler: {},
            promptHandler: { prompted.append($0.version) }
        )

        await store.checkNow(userInitiated: false)
        XCTAssertEqual(store.availableRelease?.version, "2.1.0")
        XCTAssertEqual(prompted, ["2.1.0"])

        // Repeat background check doesn't re-prompt for the same version in the same launch
        await store.checkNow(userInitiated: false)
        XCTAssertEqual(prompted, ["2.1.0"])

        // Skipping suppresses background checks, but manual check still reveals it
        store.skipVersion("2.1.0")
        XCTAssertNil(store.availableRelease)
        await store.checkNow(userInitiated: false)
        XCTAssertNil(store.availableRelease)

        await store.checkNow(userInitiated: true)
        XCTAssertEqual(store.availableRelease?.version, "2.1.0")
    }
}
