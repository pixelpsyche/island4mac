import XCTest
import AppKit
import Darwin
@testable import island4mac

/// Verifies that long-lived plugin runtime, cache, clipboard, and agent socket components release
/// memory, file descriptors, timers, and disk artifacts cleanly across their lifecycles.
@MainActor
final class MemoryLifecycleTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempFolder(prefix: String = "MemoryLifecycleTests") throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func makeShortSocketURL() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ml-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("h.sock")
    }

    private func makeSamplePNG(at url: URL) throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 16,
            pixelsHigh: 16,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 16, height: 16).fill()
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    private func groupAlive(_ pgid: pid_t) -> Bool {
        kill(-pgid, 0) == 0
    }

    // MARK: - PluginProcess

    func testPluginProcessDeallocatesAfterNormalExit() throws {
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var exitStatus: Int32?
        }

        let box = Box()
        weak var weakProcess: PluginProcess?

        do {
            var process: PluginProcess? = try PluginProcess.spawn(
                executable: URL(fileURLWithPath: "/bin/echo"),
                arguments: ["hello"],
                directory: FileManager.default.temporaryDirectory,
                environment: [:],
                onOutput: { _ in },
                onError: { _ in },
                onExit: { status in
                    box.lock.lock()
                    box.exitStatus = status
                    box.lock.unlock()
                }
            )
            weakProcess = process
            XCTAssertNotNil(weakProcess)
            XCTAssertTrue(waitUntil(3) {
                box.lock.lock()
                defer { box.lock.unlock() }
                return box.exitStatus == 0
            }, "process should exit cleanly with status 0")
            process = nil
        }

        XCTAssertTrue(waitUntil(2) { weakProcess == nil }, "PluginProcess must not retain itself after normal exit")
    }

    func testPluginProcessDeallocatesAfterTerminateGrace() throws {
        // 1. Cooperative process exits promptly on SIGTERM and must not stay retained for the full grace window.
        weak var weakCooperative: PluginProcess?
        let started = Date()
        do {
            var process: PluginProcess? = try PluginProcess.spawn(
                executable: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["30"],
                directory: FileManager.default.temporaryDirectory,
                environment: [:],
                onOutput: { _ in },
                onError: { _ in },
                onExit: { _ in }
            )
            weakCooperative = process
            process?.terminate(grace: 5.0)
            process = nil
        }
        XCTAssertTrue(waitUntil(2.0) { weakCooperative == nil },
                      "cooperative PluginProcess must deallocate immediately upon exit rather than waiting for grace")
        XCTAssertLessThan(Date().timeIntervalSince(started), 3.0)

        // 2. Stubborn process ignores SIGTERM; grace timer SIGKILLs it, reaps it, and releases PluginProcess.
        weak var weakStubborn: PluginProcess?
        var stubbornPID: pid_t = 0
        do {
            var process: PluginProcess? = try PluginProcess.spawn(
                executable: URL(fileURLWithPath: "/usr/bin/perl"),
                arguments: ["-e", #"$SIG{TERM}="IGNORE"; sleep 30"#],
                directory: FileManager.default.temporaryDirectory,
                environment: [:],
                onOutput: { _ in },
                onError: { _ in },
                onExit: { _ in }
            )
            stubbornPID = try XCTUnwrap(process?.pid)
            weakStubborn = process
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            process?.terminate(grace: 0.25)
            process = nil
        }
        XCTAssertTrue(waitUntil(3.0) { weakStubborn == nil },
                      "stubborn PluginProcess must deallocate once SIGKILL terminates and reaps it")
        XCTAssertFalse(groupAlive(stubbornPID), "process group must be gone after terminate(grace:)")
    }

    // MARK: - PluginFolderMonitor

    func testPluginFolderMonitorDeallocatesAfterStop() throws {
        let root = try makeTempFolder(prefix: "FolderMonitor")
        let sub = root.appendingPathComponent("demo", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)

        weak var weakMonitor: PluginFolderMonitor?
        do {
            var monitor: PluginFolderMonitor? = PluginFolderMonitor(folder: root, delay: 0.05) {}
            weakMonitor = monitor
            monitor?.start()
            XCTAssertEqual(monitor?.watchedFolderCount, 2, "watches root folder and its subfolder")
            monitor?.stop()
            XCTAssertEqual(monitor?.watchedFolderCount, 0, "stop() cancels and drops all watch sources")
            monitor = nil
        }

        XCTAssertTrue(waitUntil(1.0) { weakMonitor == nil }, "PluginFolderMonitor must deallocate cleanly after stop()")
    }

    // MARK: - ThumbnailService & PluginImageLoader

    func testThumbnailServiceAndPluginImageLoaderPurgeForIdle() async throws {
        let folder = try makeTempFolder(prefix: "ThumbPurge")
        let pngURL = folder.appendingPathComponent("swatch.png")
        try makeSamplePNG(at: pngURL)

        ThumbnailService.shared.purgeForIdle()
        PluginImageLoader.shared.purgeForIdle()

        let thumb = await ThumbnailService.shared.generateThumbnail(for: pngURL)
        XCTAssertNotNil(thumb)
        XCTAssertTrue(ThumbnailService.shared.hasCachedThumbnail(for: pngURL))
        XCTAssertEqual(ThumbnailService.shared.inFlightCount, 0)

        let pluginImage = PluginImage.file(pngURL.path)
        let loaded = await PluginImageLoader.shared.image(for: pluginImage, size: 64)
        XCTAssertNotNil(loaded)
        XCTAssertTrue(PluginImageLoader.shared.isCached(pluginImage, size: 64))
        XCTAssertEqual(PluginImageLoader.shared.inFlightCount, 0)

        ThumbnailService.shared.purgeForIdle()
        PluginImageLoader.shared.purgeForIdle()

        XCTAssertFalse(ThumbnailService.shared.hasCachedThumbnail(for: pngURL),
                       "ThumbnailService.purgeForIdle() must evict cached thumbnails")
        XCTAssertFalse(PluginImageLoader.shared.isCached(pluginImage, size: 64),
                       "PluginImageLoader.purgeForIdle() must evict cached images")
        XCTAssertEqual(PluginImageLoader.shared.inFlightCount, 0)
    }

    // MARK: - ClipboardStore

    func testClipboardStoreKeepsImagesOnDiskAndCleansUpEvictedAndOrphanedFiles() throws {
        let folder = try makeTempFolder(prefix: "ClipboardMem")
        let store = ClipboardStore(folder: folder, settings: ClipboardStore.Settings(maxItems: 2, keepHours: 24))
        defer { store.stop() }

        let bytes1 = Data([0x89, 0x50, 0x4E, 0x47, 0x01])
        let bytes2 = Data([0x89, 0x50, 0x4E, 0x47, 0x02])
        let bytes3 = Data([0x89, 0x50, 0x4E, 0x47, 0x03])

        store.addItem(content: "[Image]", type: .image, sourceBundleID: nil, sourceAppName: "Test", imageData: bytes1)
        let firstID = try XCTUnwrap(store.items.first?.id)
        let firstFile = store.imageFolder.appendingPathComponent("\(firstID.uuidString).png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstFile.path))

        store.addItem(content: "[Image]", type: .image, sourceBundleID: nil, sourceAppName: "Test", imageData: bytes2)
        store.addItem(content: "[Image]", type: .image, sourceBundleID: nil, sourceAppName: "Test", imageData: bytes3)

        // Eviction by maxItems must remove the evicted image's file from disk.
        XCTAssertEqual(store.items.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstFile.path),
                       "evicted clipboard image file must be deleted from disk")

        // history.json stores digests only, never inline base64 imageData.
        let historyText = try String(contentsOf: folder.appendingPathComponent("history.json"), encoding: .utf8)
        XCTAssertFalse(historyText.contains("imageData"), "history.json must not inline image bytes")
        XCTAssertTrue(historyText.contains("imageDigest"))

        // Plant an orphan file in Images/ and verify clearAll() cleans both kept and orphaned files.
        let orphan = store.imageFolder.appendingPathComponent("orphan-leftover.png")
        try Data([1, 2, 3]).write(to: orphan)
        store.clearAll()

        let remainingAfterClear = (try? FileManager.default.contentsOfDirectory(atPath: store.imageFolder.path)) ?? []
        XCTAssertTrue(remainingAfterClear.isEmpty, "clearAll() must leave zero files or orphans in Images/")

        // Also verify load() cleans up orphans without disturbing active items.
        store.addItem(content: "[Image]", type: .image, sourceBundleID: nil, sourceAppName: "Test", imageData: bytes2)
        let orphanOnDisk = store.imageFolder.appendingPathComponent("stale-orphan.png")
        try Data([9, 9, 9]).write(to: orphanOnDisk)

        let reloaded = ClipboardStore(folder: folder, settings: ClipboardStore.Settings(maxItems: 2, keepHours: 24))
        defer { reloaded.stop() }
        reloaded.load()

        let remainingAfterLoad = (try? FileManager.default.contentsOfDirectory(atPath: reloaded.imageFolder.path)) ?? []
        XCTAssertEqual(remainingAfterLoad.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanOnDisk.path),
                       "load() must prune orphaned image files from disk")
    }

    // MARK: - AgentHookServer & AgentsCoreService

    func testAgentsCoreServiceAndSessionStoreCleanUpAndDeallocate() throws {
        let socketURL = try makeShortSocketURL()
        weak var weakService: AgentsCoreService?
        weak var weakStore: AgentSessionStore?

        do {
            var store: AgentSessionStore? = AgentSessionStore()
            var service: AgentsCoreService? = AgentsCoreService(store: store)
            weakStore = store
            weakService = service

            service?.start(socketURL: socketURL, refreshInstalledHooks: false)
            XCTAssertEqual(service?.isRunning, true)
            XCTAssertTrue(FileManager.default.fileExists(atPath: socketURL.path))
            XCTAssertEqual(store?.isPruningTimerActive, false, "pruning timer must stay stopped when sessions is empty")

            // Adding a session arms the pruning timer; ending it disarms the timer immediately.
            let now = Date()
            store?.apply(AgentHookEvent(kind: .userPromptSubmit, sessionID: "s-life", time: now), now: now)
            XCTAssertEqual(store?.isPruningTimerActive, true)

            store?.apply(AgentHookEvent(kind: .sessionEnd, sessionID: "s-life", time: now.addingTimeInterval(1)), now: now.addingTimeInterval(1))
            XCTAssertEqual(store?.sessions.isEmpty, true)
            XCTAssertEqual(store?.isPruningTimerActive, false, "pruning timer must stop once sessions becomes empty")

            // Pending prompts are strictly bounded and evicted prompts close their reply sockets.
            var hookEnds: [FileHandle] = []
            for i in 0..<(AgentSessionStore.maxPendingPrompts + 3) {
                var fds: [Int32] = [0, 0]
                XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
                let reply = AgentHookReply(fd: fds[0])
                hookEnds.append(FileHandle(fileDescriptor: fds[1], closeOnDealloc: true))
                var req = AgentHookEvent(kind: .permissionRequest, sessionID: "s-cap", time: now.addingTimeInterval(Double(i)))
                req.toolName = "Bash"
                req.permission = AgentPermission(toolName: "Bash", summary: "Run \(i)", detail: "echo \(i)", alwaysAllowDescription: nil)
                req.canReply = true
                store?.apply(req, reply: reply, now: now.addingTimeInterval(Double(i)))
            }
            XCTAssertEqual(store?.pendingPrompts.count, AgentSessionStore.maxPendingPrompts)
            // The oldest evicted reply socket must be closed (immediate EOF).
            XCTAssertTrue(hookEnds[0].readDataToEndOfFile().isEmpty)

            service?.stop()
            XCTAssertEqual(service?.isRunning, false)
            XCTAssertFalse(FileManager.default.fileExists(atPath: socketURL.path), "stop() must unlink the Unix socket")
            XCTAssertEqual(store?.pendingPrompts.isEmpty, true)
            XCTAssertEqual(store?.isPruningTimerActive, false)

            service = nil
            store = nil
        }

        XCTAssertTrue(waitUntil(2.0) { weakService == nil && weakStore == nil },
                      "AgentsCoreService and AgentSessionStore must deallocate cleanly after stop()")
    }

    func testAgentHookServerUnblocksStuckClientAndDeallocatesOnStop() throws {
        let socketURL = try makeShortSocketURL()
        weak var weakServer: AgentHookServer?
        var clientFD: Int32 = -1
        defer { if clientFD >= 0 { Darwin.close(clientFD) } }

        do {
            var server: AgentHookServer? = AgentHookServer(socketURL: socketURL) { _, reply in
                reply?.close()
            }
            weakServer = server
            try server?.start()

            // Connect a client that sends partial bytes and stalls without closing (slow-loris).
            clientFD = socket(AF_UNIX, SOCK_STREAM, 0)
            XCTAssertGreaterThanOrEqual(clientFD, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let pathBytes = Array(socketURL.path.utf8)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: pathBytes) }
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(clientFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            XCTAssertEqual(connected, 0)
            let partial = Array("{\"agent\":\"claude\"}\n{\"partial\":".utf8)
            _ = partial.withUnsafeBytes { Darwin.send(clientFD, $0.baseAddress, $0.count, 0) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))

            server?.stop()
            server = nil
        }

        XCTAssertTrue(waitUntil(2.0) { weakServer == nil },
                      "AgentHookServer must deallocate cleanly even if a client stalled before stop()")
        XCTAssertFalse(FileManager.default.fileExists(atPath: socketURL.path))
    }
}
