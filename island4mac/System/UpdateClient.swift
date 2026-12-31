import CryptoKit
import Foundation
import Security

/// Updates the app from its GitHub releases: finds the latest, verifies its optional SHA-256 checksum and code
/// signature against this app's designated requirement (matching bundle ID and Developer ID certificate, which also
/// preserves macOS permissions across updates), and atomically replaces the running bundle.
nonisolated struct UpdateClient: Sendable {
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/pixelpsyche/island4mac/releases/latest")!

    var latestRelease = UpdateClient.latestReleaseURL
    var session: URLSession = .shared

    struct Release: Equatable, Sendable {
        let version: String
        /// The DMG asset (HTTPS only)
        let download: URL
        /// Its release page on GitHub
        let page: URL
        /// Optional `.sha256` sidecar asset published alongside the DMG
        let checksumURL: URL?
        /// Markdown release notes from GitHub
        let notes: String?
        /// When the release was published on GitHub
        let publishedAt: Date?

        init(
            version: String,
            download: URL,
            page: URL,
            checksumURL: URL? = nil,
            notes: String? = nil,
            publishedAt: Date? = nil
        ) {
            self.version = version
            self.download = download
            self.page = page
            self.checksumURL = checksumURL
            self.notes = notes
            self.publishedAt = publishedAt
        }
    }

    enum CheckResult: Equatable, Sendable {
        case upToDate(etag: String?)
        case updateAvailable(Release, etag: String?)
        case notModified
    }

    enum InstallPhase: Equatable, Sendable {
        case downloading(progress: Double?)
        case verifying
        case installing
    }

    enum UpdateError: Error, CustomStringConvertible, Equatable, Sendable {
        case http(Int)
        case rateLimited(resetAt: Date?)
        case translocated
        case notWritable(String)
        case toolFailed(String, Int32)
        case noApp
        case invalidChecksumFile
        case checksumMismatch(expected: String, actual: String)
        case untrusted(OSStatus)
        case wrongVersion(expected: String, found: String)

        var description: String {
            switch self {
            case .http(let status):
                return "GitHub returned HTTP \(status)"
            case .rateLimited(let resetAt):
                if let resetAt {
                    let formatted = resetAt.formatted(date: .omitted, time: .shortened)
                    return "GitHub API rate limit reached; try again after \(formatted)"
                }
                return "GitHub API rate limit reached; try again later"
            case .translocated:
                return "the app is running from a temporary copy macOS made of it; move it to Applications first"
            case .notWritable(let folder):
                return "couldn't write to \(folder); move island4mac to Applications or update manually"
            case .toolFailed(let tool, let status):
                return "\(tool) failed (exit \(status))"
            case .noApp:
                return "the DMG holds no app"
            case .invalidChecksumFile:
                return "the release's SHA-256 checksum file couldn't be read"
            case .checksumMismatch:
                return "the downloaded DMG failed SHA-256 verification"
            case .untrusted(let status):
                return "the downloaded app isn't signed like this one (\(status))"
            case .wrongVersion(let expected, let found):
                return "the DMG holds version \(found), not \(expected)"
            }
        }
    }

    /// Checks GitHub's latest release using conditional ETag caching so background polling doesn't burn API quota.
    func checkForUpdate(currentVersion: String, etag: String? = nil) async throws -> CheckResult {
        var request = URLRequest(url: latestRelease)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("island4mac/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await fetchData(for: request)
        let http = response as? HTTPURLResponse
        let responseETag = http?.value(forHTTPHeaderField: "ETag")

        if let status = http?.statusCode {
            if status == 304 { return .notModified }
            if status == 404 { return .upToDate(etag: nil) }
            if (status == 403 || status == 429), http?.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
                let reset = http?.value(forHTTPHeaderField: "X-RateLimit-Reset")
                    .flatMap(TimeInterval.init)
                    .map(Date.init(timeIntervalSince1970:))
                throw UpdateError.rateLimited(resetAt: reset)
            }
            if !(200..<300).contains(status) {
                throw UpdateError.http(status)
            }
        }

        guard let release = try Self.release(from: data),
              Version.isVersion(release.version, newerThan: currentVersion) else {
            return .upToDate(etag: responseETag)
        }
        return .updateAvailable(release, etag: responseETag)
    }

    /// The latest release, when it is newer than `version`. Nil when there is none, or none with a DMG.
    func newerRelease(than version: String) async throws -> Release? {
        switch try await checkForUpdate(currentVersion: version) {
        case .updateAvailable(let release, _): return release
        case .upToDate, .notModified: return nil
        }
    }

    /// Fails fast before downloading if the running app cannot be replaced in place.
    static func preflightInstall(over app: URL) throws {
        guard !app.path.contains("/AppTranslocation/") else { throw UpdateError.translocated }
        let parent = app.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            throw UpdateError.notWritable(parent.path)
        }
    }

    /// Downloads the release's DMG with progress, verifies its optional SHA-256 and Developer ID code signature, and
    /// atomically puts the new app in place of `app`. The running app keeps running old code until `relaunch`.
    func install(
        _ release: Release,
        over app: URL,
        onPhase: (@Sendable (InstallPhase) -> Void)? = nil
    ) async throws {
        try Self.preflightInstall(over: app)

        let fileManager = FileManager.default
        let work = fileManager.temporaryDirectory.appendingPathComponent("update-\(UUID().uuidString)")
        // On the app's volume, so putting it in place is an atomic rename
        let staging = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer {
            try? fileManager.removeItem(at: work)
            try? fileManager.removeItem(at: staging)
        }
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)

        onPhase?(.downloading(progress: 0))
        let dmg = work.appendingPathComponent("update.dmg")
        try await downloadFile(from: release.download, to: dmg) { fraction in
            onPhase?(.downloading(progress: fraction))
        }
        try Task.checkCancellation()

        onPhase?(.verifying)
        if let checksumURL = release.checksumURL {
            try await verifyChecksum(of: dmg, checksumURL: checksumURL, assetName: release.download.lastPathComponent)
        }
        try Task.checkCancellation()

        let mount = work.appendingPathComponent("mount")
        try fileManager.createDirectory(at: mount, withIntermediateDirectories: true)
        try await run("/usr/bin/hdiutil", ["attach", dmg.path, "-mountpoint", mount.path, "-nobrowse", "-readonly", "-noautoopen", "-quiet"])
        let staged = staging.appendingPathComponent(app.lastPathComponent)
        do {
            let apps = try fileManager.contentsOfDirectory(at: mount, includingPropertiesForKeys: [.isSymbolicLinkKey])
                .filter { $0.pathExtension == "app" && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true }
            guard let found = apps.first else { throw UpdateError.noApp }
            // ditto keeps the bundle exactly as signed
            try await run("/usr/bin/ditto", [found.path, staged.path])
        } catch {
            try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"], cancellable: false)
            throw error
        }
        try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"], cancellable: false)
        try Task.checkCancellation()

        try Self.checkSignature(of: staged)
        let found = Bundle(url: staged)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        guard found == release.version else { throw UpdateError.wrongVersion(expected: release.version, found: found) }

        onPhase?(.installing)
        _ = try fileManager.replaceItemAt(app, withItemAt: staged)
    }

    /// Opens the app at `app` once this process has quit, which the caller does next.
    static func relaunch(_ app: URL) {
        let process = Process()
        // A one-line wait in sh rather than a helper program: it has to outlive this process, and a helper would sit
        // in the bundle that was just replaced. Gives up waiting after 30 s; the pid and path are arguments, not code
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            #"for i in $(/usr/bin/seq 300); do /bin/kill -0 "$0" 2>/dev/null || break; /bin/sleep 0.1; done; /usr/bin/open "$1""#,
            String(getpid()),
            app.path,
        ]
        try? process.run()
    }

    // MARK: - Parsing & Verification Helpers

    /// The release GitHub's API describes, if it is published (non-draft, non-prerelease) and has an HTTPS DMG.
    static func release(from data: Data) throws -> Release? {
        struct GitHubRelease: Decodable {
            struct Asset: Decodable {
                let name: String
                let browserDownloadUrl: URL
            }
            let tagName: String
            let htmlUrl: URL
            let body: String?
            let publishedAt: String?
            let draft: Bool?
            let prerelease: Bool?
            let assets: [Asset]
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(GitHubRelease.self, from: data)
        if release.draft == true || release.prerelease == true { return nil }

        let version = release.tagName.hasPrefix("v") ? String(release.tagName.dropFirst()) : release.tagName
        let dmgs = release.assets.filter { $0.name.hasSuffix(".dmg") && $0.browserDownloadUrl.scheme == "https" }
        // Prefer the versioned DMG (e.g. island4mac-2.0.0.dmg) so it pairs cleanly with its .sha256 sidecar
        guard let dmg = dmgs.first(where: { $0.name.contains(version) }) ?? dmgs.first else { return nil }

        let checksumAssets = release.assets.filter { $0.name.hasSuffix(".sha256") && $0.browserDownloadUrl.scheme == "https" }
        let checksumURL = (
            checksumAssets.first(where: { $0.name == "\(dmg.name).sha256" })
            ?? checksumAssets.first(where: { $0.name.contains(version) })
            ?? (checksumAssets.count == 1 ? checksumAssets.first : nil)
        )?.browserDownloadUrl

        let trimmedNotes = release.body?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = (trimmedNotes?.isEmpty == false) ? trimmedNotes : nil

        let publishedAt: Date? = release.publishedAt.flatMap { raw in
            let formatter = ISO8601DateFormatter()
            return formatter.date(from: raw)
        }

        return Release(
            version: version,
            download: dmg.browserDownloadUrl,
            page: release.htmlUrl,
            checksumURL: checksumURL,
            notes: notes,
            publishedAt: publishedAt
        )
    }

    /// Parses a standard `shasum -a 256` file (`<64-hex>  <filename>`) or bare 64-char hex digest.
    static func parseSHA256(from text: String, expectedFileName: String? = nil) -> String? {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var fallback: String?
        for line in lines {
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let first = parts.first, first.count == 64,
                  first.allSatisfy({ $0.isASCII && ($0.isHexDigit) }) else { continue }
            let digest = first.lowercased()
            if let expectedFileName, parts.count > 1 {
                let name = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " *"))
                if name == expectedFileName || name.hasSuffix("/\(expectedFileName)") {
                    return digest
                }
            }
            if fallback == nil { fallback = digest }
        }
        return fallback
    }

    /// Computes SHA-256 of a file by streaming 64 KB chunks so large DMGs never spike memory.
    static func sha256Hex(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            // Drain bridged NSData from FileHandle.read on each chunk so large DMGs stay at ~64 KB peak memory
            let didRead = try autoreleasepool { () -> Bool in
                let chunk = try handle.read(upToCount: 64 * 1024)
                guard let chunk, !chunk.isEmpty else { return false }
                hasher.update(data: chunk)
                return true
            }
            if !didRead { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Uses a short-lived ephemeral session with no URLCache when using the default shared session,
    /// while preserving custom injected sessions (e.g. URLProtocol mocks in unit tests).
    private func fetchData(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard session === URLSession.shared else {
            return try await session.data(for: request)
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let ephemeral = URLSession(configuration: config)
        defer { ephemeral.finishTasksAndInvalidate() }
        return try await ephemeral.data(for: request)
    }

    private func verifyChecksum(of dmg: URL, checksumURL: URL, assetName: String) async throws {
        var request = URLRequest(url: checksumURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await fetchData(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw UpdateError.http(status)
        }
        guard let text = String(data: data, encoding: .utf8),
              let expected = Self.parseSHA256(from: text, expectedFileName: assetName) else {
            throw UpdateError.invalidChecksumFile
        }
        let actual = try Self.sha256Hex(of: dmg)
        guard actual == expected else {
            throw UpdateError.checksumMismatch(expected: expected, actual: actual)
        }
    }

    /// Downloads `url` straight to `destination` using a short-lived ephemeral session so no URLCache stays resident.
    private func downloadFile(
        from url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Double?) -> Void
    ) async throws {
        let config: URLSessionConfiguration = (session === URLSession.shared)
            ? .ephemeral
            : (session.configuration.copy() as? URLSessionConfiguration ?? .ephemeral)
        config.urlCache = nil
        let delegate = DownloadDelegate(destination: destination, onProgress: onProgress)
        let downloadSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { downloadSession.finishTasksAndInvalidate() }

        let taskBox = DownloadTaskBox()
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    delegate.setContinuation(continuation)
                    let task = downloadSession.downloadTask(with: url)
                    taskBox.set(task)
                    task.resume()
                }
            } onCancel: {
                taskBox.cancel()
            }
        } catch {
            downloadSession.invalidateAndCancel()
            throw error
        }
    }

    /// The app must satisfy the running app's designated requirement: its identifier and signing certificate.
    private static func checkSignature(of app: URL) throws {
        var running: SecCode?
        var runningStatic: SecStaticCode?
        var requirement: SecRequirement?
        var update: SecStaticCode?
        var status = SecCodeCopySelf([], &running)
        if status == errSecSuccess, let running { status = SecCodeCopyStaticCode(running, [], &runningStatic) }
        if status == errSecSuccess, let runningStatic { status = SecCodeCopyDesignatedRequirement(runningStatic, [], &requirement) }
        if status == errSecSuccess { status = SecStaticCodeCreateWithPath(app as CFURL, [], &update) }
        guard status == errSecSuccess, let requirement, let update else { throw UpdateError.untrusted(status) }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        status = SecStaticCodeCheckValidity(update, flags, requirement)
        guard status == errSecSuccess else { throw UpdateError.untrusted(status) }
    }

    private func run(_ tool: String, _ arguments: [String], cancellable: Bool = true) async throws {
        let processBox = ProcessBox()
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                process.terminationHandler = { finished in
                    finished.terminationHandler = nil
                    continuation.resume(returning: finished.terminationStatus)
                }
                do {
                    try process.run()
                    processBox.set(process)
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if cancellable {
                processBox.terminate()
            }
        }
        if cancellable {
            try Task.checkCancellation()
        }
        guard status == 0 else { throw UpdateError.toolFailed(URL(fileURLWithPath: tool).lastPathComponent, status) }
    }
}

// MARK: - Streaming Download Delegate

private nonisolated final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var terminated = false

    func set(_ process: Process) {
        lock.lock()
        self.process = process
        let shouldTerminate = terminated
        lock.unlock()
        if shouldTerminate && process.isRunning { process.terminate() }
    }

    func terminate() {
        lock.lock()
        terminated = true
        let active = process
        lock.unlock()
        if let active, active.isRunning { active.terminate() }
    }
}

private nonisolated final class DownloadTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    func set(_ task: URLSessionDownloadTask) {
        lock.lock()
        self.task = task
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { task.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let active = task
        lock.unlock()
        active?.cancel()
    }
}

private nonisolated final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let destination: URL
    private let onProgress: @Sendable (Double?) -> Void
    private var lastReportedPercent = -1
    private var moveError: Error?
    private var finished = false
    private var continuation: CheckedContinuation<Void, Error>?

    init(destination: URL, onProgress: @escaping @Sendable (Double?) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func setContinuation(_ continuation: CheckedContinuation<Void, Error>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else {
            onProgress(nil)
            return
        }
        let fraction = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        let percent = Int((fraction * 50).rounded()) // Throttle updates to 2% increments
        lock.lock()
        let shouldReport = percent != lastReportedPercent
        if shouldReport { lastReportedPercent = percent }
        lock.unlock()
        if shouldReport { onProgress(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            lock.lock()
            moveError = UpdateClient.UpdateError.http(status)
            lock.unlock()
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            onProgress(1.0)
        } catch {
            lock.lock()
            moveError = error
            lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        let savedMoveError = moveError
        lock.unlock()

        if let error {
            if (error as NSError).code == NSURLErrorCancelled {
                cont?.resume(throwing: CancellationError())
            } else {
                cont?.resume(throwing: error)
            }
        } else if let savedMoveError {
            cont?.resume(throwing: savedMoveError)
        } else {
            cont?.resume(returning: ())
        }
    }
}
