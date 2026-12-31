import Foundation
import Combine
import AppKit
import ImageIO
import UniformTypeIdentifiers
import OSLog

/// System-wide now playing (any app that reports to Control Center: Music, Spotify, browsers, video players…).
///
/// mediaremoted refuses now-playing reads from third-party processes, so reading goes through
/// libMediaRemoteAdapter.dylib loaded into the Apple-signed /usr/bin/perl, which streams JSON lines.
/// Sending commands is still allowed from the app itself.
@MainActor
final class NowPlayingClient: ObservableObject {
    @Published var currentState: NowPlayingState = .idle

    /// libMediaRemoteAdapter.dylib: in the app's Frameworks, or beside a plugin's program
    let adapterURL: URL?

    /// Upper bound on buffered stdout bytes so a malformed/unterminated stream cannot grow unboundedly
    private static let maxBufferSize = 16 * 1024 * 1024
    /// Maximum pixel dimension for decoded cover art; larger images are downsampled with ImageIO
    private static let maxArtworkPixelSize = 512
    /// Raw artwork payloads up to this size and within `maxArtworkPixelSize` are kept without re-encoding
    private static let maxRawArtworkBytes = 256 * 1024

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "NowPlaying")

    private var helper: Process?
    private var helperInput: Pipe?
    private var helperOutput: Pipe?
    private var outputBuffer = Data()
    private var isRunning = false
    private var recentCrashes: [Date] = []
    private var restartWork: DispatchWorkItem?
    private var launchGeneration: UInt64 = 0

    private typealias MRMediaRemoteSendCommandFunction = @convention(c) (Int32, CFDictionary?) -> Bool
    private typealias MRMediaRemoteSetElapsedTimeFunction = @convention(c) (Double) -> Void

    private var MRMediaRemoteSendCommandFunc: MRMediaRemoteSendCommandFunction?
    private var MRMediaRemoteSetElapsedTimeFunc: MRMediaRemoteSetElapsedTimeFunction?

    /// MRMediaRemoteCommand values
    private enum Command: Int32 {
        case play = 0
        case pause = 1
        case togglePlayPause = 2
        case nextTrack = 4
        case previousTrack = 5
    }

    /// Perl only loads the adapter and hands control to it; the adapter never returns.
    private static let helperScript = """
        use DynaLoader;
        my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
        my $sym = DynaLoader::dl_find_symbol($lib, "mediaremote_adapter_stream") or die "adapter entry point missing";
        DynaLoader::dl_install_xsub("main::stream", $sym);
        stream();
        """

    init(adapterURL: URL?) {
        self.adapterURL = adapterURL
        loadCommandFunctions()
    }

    deinit {
        restartWork?.cancel()
        restartWork = nil
        helperOutput?.fileHandleForReading.readabilityHandler = nil
        try? helperOutput?.fileHandleForReading.close()
        try? helperOutput?.fileHandleForWriting.close()
        helper?.terminationHandler = nil
        if helper?.isRunning == true { helper?.terminate() }
        try? helperInput?.fileHandleForWriting.close()
        try? helperInput?.fileHandleForReading.close()
    }

    // MARK: - Lifecycle

    func start() {
        guard !isRunning else { return }
        isRunning = true
        recentCrashes.removeAll(keepingCapacity: false)
        launchHelper()
    }

    func stop() {
        isRunning = false
        launchGeneration &+= 1
        restartWork?.cancel()
        restartWork = nil
        recentCrashes.removeAll(keepingCapacity: false)
        helperOutput?.fileHandleForReading.readabilityHandler = nil
        try? helperOutput?.fileHandleForReading.close()
        try? helperOutput?.fileHandleForWriting.close()
        helperOutput = nil
        outputBuffer.removeAll(keepingCapacity: false)
        helper?.terminationHandler = nil
        helper?.terminate()
        helper = nil
        // Closing stdin also makes the adapter exit if terminate() raced with launch.
        try? helperInput?.fileHandleForWriting.close()
        try? helperInput?.fileHandleForReading.close()
        helperInput = nil
        if currentState != .idle {
            currentState = .idle
        }
    }

    private func launchHelper() {
        restartWork?.cancel()
        restartWork = nil
        guard let adapterURL, FileManager.default.fileExists(atPath: adapterURL.path) else {
            logger.error("libMediaRemoteAdapter.dylib is missing")
            return
        }

        launchGeneration &+= 1
        let generation = launchGeneration

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", Self.helperScript, adapterURL.path]

        // The adapter exits when stdin closes, so it never outlives the app.
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        outputBuffer.removeAll(keepingCapacity: false)
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = autoreleasepool { handle.availableData }
            // End of file: stop listening, or this is called again at once, forever (stop() clears the
            // termination handler that would otherwise do it)
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            // A line can span chunks, so keep them in order (Task hops don't guarantee that).
            DispatchQueue.main.async { [weak self] in
                guard let self, self.launchGeneration == generation else { return }
                self.consume(chunk)
            }
        }
        process.terminationHandler = { [weak self] process in
            output.fileHandleForReading.readabilityHandler = nil
            let status = process.terminationStatus
            DispatchQueue.main.async { [weak self] in
                guard let self, self.launchGeneration == generation else { return }
                self.helperDidExit(status: status)
            }
        }

        do {
            try process.run()
            helper = process
            helperInput = input
            helperOutput = output
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            try? input.fileHandleForReading.close()
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
            logger.error("Failed to launch now-playing helper: \(error.localizedDescription)")
        }
    }

    private func helperDidExit(status: Int32) {
        helperOutput?.fileHandleForReading.readabilityHandler = nil
        try? helperOutput?.fileHandleForReading.close()
        try? helperOutput?.fileHandleForWriting.close()
        helperOutput = nil
        try? helperInput?.fileHandleForWriting.close()
        try? helperInput?.fileHandleForReading.close()
        helperInput = nil
        helper?.terminationHandler = nil
        helper = nil
        outputBuffer.removeAll(keepingCapacity: false)

        if currentState != .idle {
            currentState = .idle
        }
        guard isRunning else { return }

        // Restart after a crash, but give up if it keeps dying.
        let now = Date()
        recentCrashes = recentCrashes.filter { now.timeIntervalSince($0) < 60 } + [now]
        guard recentCrashes.count <= 5 else {
            logger.error("Now-playing helper keeps exiting (status \(status)); giving up")
            isRunning = false
            return
        }
        logger.warning("Now-playing helper exited with status \(status); restarting")
        restartWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.restartWork = nil
            guard self.isRunning, self.helper == nil else { return }
            self.launchHelper()
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    // MARK: - Stream Parsing

    private func consume(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        outputBuffer.append(chunk)

        // Only the newest complete line matters; earlier ones are already stale.
        guard let lastNewline = outputBuffer.lastIndex(of: UInt8(ascii: "\n")) else {
            if outputBuffer.count > Self.maxBufferSize {
                logger.error("Now-playing stream exceeded \(Self.maxBufferSize) bytes without a newline; dropping buffer")
                outputBuffer.removeAll(keepingCapacity: false)
            }
            return
        }

        // Scan backwards from `lastNewline` to isolate just the newest non-empty line without splitting every older line.
        var lineEnd = lastNewline
        while lineEnd > outputBuffer.startIndex {
            let prevNewline = outputBuffer[outputBuffer.startIndex..<lineEnd].lastIndex(of: UInt8(ascii: "\n"))
            let lineStart = prevNewline.map { outputBuffer.index(after: $0) } ?? outputBuffer.startIndex
            if lineStart < lineEnd {
                let lineData = Data(outputBuffer[lineStart..<lineEnd])
                let afterLast = outputBuffer.index(after: lastNewline)
                if afterLast == outputBuffer.endIndex {
                    outputBuffer.removeAll(keepingCapacity: false)
                } else {
                    outputBuffer = Data(outputBuffer[afterLast...])
                }
                decodeAndApply(lineData)
                return
            }
            guard let prevNewline else { break }
            lineEnd = prevNewline
        }

        let afterLast = outputBuffer.index(after: lastNewline)
        if afterLast == outputBuffer.endIndex {
            outputBuffer.removeAll(keepingCapacity: false)
        } else {
            outputBuffer = Data(outputBuffer[afterLast...])
        }
    }

    private func decodeAndApply(_ lineData: Data) {
        autoreleasepool {
            do {
                let payload = try JSONDecoder().decode(Payload.self, from: lineData)
                let newState = payload.state
                if newState != currentState {
                    currentState = newState
                }
            } catch {
                logger.error("Unreadable now-playing payload: \(error.localizedDescription)")
            }
        }
    }

    /// One line from MediaRemoteAdapter; `{}` means nothing is playing.
    private struct Payload: Decodable {
        var playing: Bool?
        var bundleID: String?
        var parentBundleID: String?
        var title: String?
        var artist: String?
        var album: String?
        var duration: Double?
        var elapsed: Double?
        var rate: Double?
        var timestamp: Double?
        var artwork: String?

        var state: NowPlayingState {
            guard let playing else { return .idle }
            return NowPlayingState(
                isPlaying: playing,
                playbackRate: rate ?? (playing ? 1 : 0),
                title: title ?? "",
                artist: artist ?? "",
                album: album ?? "",
                duration: duration ?? 0,
                position: elapsed ?? 0,
                positionTimestamp: timestamp.map(Date.init(timeIntervalSince1970:)) ?? Date(),
                // Web players report a helper process; the browser is the app the user knows.
                sourceApp: parentBundleID ?? bundleID ?? "",
                artworkData: artwork.flatMap(Self.decodeBoundedArtwork)
            )
        }

        /// Decodes base64 artwork inside an autoreleasepool and downsamples oversized covers via ImageIO
        /// so megabyte PNG/TIFF buffers are never retained in `currentState` or written verbatim to disk.
        private static func decodeBoundedArtwork(_ base64: String) -> Data? {
            autoreleasepool {
                guard let raw = Data(base64Encoded: base64), !raw.isEmpty,
                      raw.count <= NowPlayingClient.maxBufferSize else { return nil }
                let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
                guard let source = CGImageSourceCreateWithData(raw as CFData, sourceOptions as CFDictionary) else {
                    return raw.count <= NowPlayingClient.maxRawArtworkBytes ? raw : nil
                }
                let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
                let width = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
                let height = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
                if max(width, height) <= NowPlayingClient.maxArtworkPixelSize, raw.count <= NowPlayingClient.maxRawArtworkBytes {
                    return raw
                }
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: NowPlayingClient.maxArtworkPixelSize,
                ]
                guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
                    return raw.count <= NowPlayingClient.maxRawArtworkBytes ? raw : nil
                }
                let output = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
                    return raw.count <= NowPlayingClient.maxRawArtworkBytes ? raw : nil
                }
                let destOptions: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
                CGImageDestinationAddImage(destination, cgImage, destOptions as CFDictionary)
                guard CGImageDestinationFinalize(destination) else {
                    return raw.count <= NowPlayingClient.maxRawArtworkBytes ? raw : nil
                }
                return output as Data
            }
        }
    }

    // MARK: - Commands

    private func loadCommandFunctions() {
        let bundleURL = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework")
        guard let bundle = CFBundleCreate(kCFAllocatorDefault, bundleURL as CFURL) else { return }

        if let ptr = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteSendCommand" as CFString) {
            MRMediaRemoteSendCommandFunc = unsafeBitCast(ptr, to: MRMediaRemoteSendCommandFunction.self)
        }
        if let ptr = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteSetElapsedTime" as CFString) {
            MRMediaRemoteSetElapsedTimeFunc = unsafeBitCast(ptr, to: MRMediaRemoteSetElapsedTimeFunction.self)
        }
    }

    private func send(_ command: Command) {
        _ = MRMediaRemoteSendCommandFunc?(command.rawValue, nil)
    }

    func playPause() { send(.togglePlayPause) }
    func nextTrack() { send(.nextTrack) }
    func previousTrack() { send(.previousTrack) }

    func seek(to position: TimeInterval) {
        MRMediaRemoteSetElapsedTimeFunc?(position)
    }
}
