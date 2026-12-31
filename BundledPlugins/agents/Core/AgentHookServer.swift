import Foundation
import OSLog

/// The open connection of a hook that waits for the island's reply: Claude Code's PermissionRequest hook,
/// asking one of Claude's questions or for a tool call. Closing it without a reply leaves it to the terminal.
nonisolated final class AgentHookReply: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32

    init(fd: Int32) {
        self.fd = fd
        // A hook the agent has already given up on mustn't take the app down with SIGPIPE or block MainActor forever
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var sendTimeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &sendTimeout, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit { close() }

    /// Sends the hook's output and closes the connection
    func send(_ output: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard fd >= 0 else { return }
        output.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.send(fd, bytes.baseAddress! + offset, bytes.count - offset, 0)
                if written < 0 {
                    if errno == EINTR { continue }
                    break
                }
                offset += written
            }
        }
        Darwin.close(fd)
        fd = -1
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }
}

/// Receives agent hook events from island-claude-hook on a Unix socket only this user can reach.
/// Pure event-driven DispatchSource I/O (zero polling timers when idle); each connection is parsed
/// off the main thread inside an autoreleasepool.
nonisolated final class AgentHookServer: @unchecked Sendable {
    enum ServerError: Error {
        case pathTooLong
        case socket(Int32)
    }

    let socketURL: URL
    /// Given the connection to reply on when the hook waits for the island to answer or allow
    private let onEvent: @Sendable (AgentHookEvent, AgentHookReply?) -> Void
    private let queue = DispatchQueue(label: "AgentHookServer")
    private let stateLock = NSLock()
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.pixelpsyche.island4mac", category: "AgentHook")
    /// Only touched on `queue` (and in `deinit` once no other references exist)
    private var listenSource: DispatchSourceRead?
    /// Guarded by `stateLock`
    private var isStopped = false
    /// Accepted client fds currently being read; guarded by `stateLock`
    private var activeClientFDs = Set<Int32>()

    /// Largest event accepted; matches the helper's 16 MB limit
    private static let maxEventSize = 16 * 1024 * 1024
    /// Maximum concurrent in-flight connections so a flood cannot exhaust fds or worker threads
    private static let maxConcurrentConnections = 32
    /// Total time allowed for a single client to deliver its payload (guards against slow-loris / stuck clients)
    private static let readTimeout: TimeInterval = 5
    /// Events after which the session's title is looked up
    private static let titleEvents: Set<AgentHookEvent.Kind> = [.sessionStart, .userPromptSubmit, .stop, .postCompact]

    init(socketURL: URL, onEvent: @escaping @Sendable (AgentHookEvent, AgentHookReply?) -> Void) {
        self.socketURL = socketURL
        self.onEvent = onEvent
    }

    deinit {
        stateLock.lock()
        isStopped = true
        let fds = activeClientFDs
        stateLock.unlock()
        for clientFD in fds {
            _ = Darwin.shutdown(clientFD, SHUT_RDWR)
        }
        if let source = listenSource {
            source.setEventHandler(handler: nil)
            source.cancel()
            listenSource = nil
            unlink(socketURL.path)
        }
    }

    func start() throws {
        try queue.sync {
            guard listenSource == nil else { return }
            try FileManager.default.createDirectory(at: socketURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let path = Array(socketURL.path.utf8)
            guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { throw ServerError.pathTooLong }
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }

            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw ServerError.socket(errno) }
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            // A socket left by an earlier run (or another copy of the app) would block the bind
            unlink(socketURL.path)
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard bound == 0, chmod(socketURL.path, 0o600) == 0, listen(fd, 64) == 0 else {
                let error = errno
                Darwin.close(fd)
                throw ServerError.socket(error)
            }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

            stateLock.lock()
            isStopped = false
            stateLock.unlock()

            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptConnections(on: fd) }
            source.setCancelHandler { Darwin.close(fd) }
            source.resume()
            listenSource = source
            logger.info("Listening for agent hooks")
        }
    }

    func stop() {
        stateLock.lock()
        isStopped = true
        let fds = activeClientFDs
        stateLock.unlock()
        // Unblock any worker currently waiting in recv() so fds and threads release immediately.
        for clientFD in fds {
            _ = Darwin.shutdown(clientFD, SHUT_RDWR)
        }
        queue.sync {
            if let source = listenSource {
                source.setEventHandler(handler: nil)
                source.cancel()
                listenSource = nil
                unlink(socketURL.path)
            }
        }
    }

    private func acceptConnections(on fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR { return }
                return
            }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            var noSigPipe: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            stateLock.lock()
            let accepted = !isStopped && activeClientFDs.count < Self.maxConcurrentConnections
            if accepted { activeClientFDs.insert(client) }
            stateLock.unlock()
            guard accepted else {
                Darwin.close(client)
                continue
            }

            // Accepted sockets inherit O_NONBLOCK; read this one blocking, with bounded timeouts instead
            _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
            let deadline = Date().addingTimeInterval(Self.readTimeout)

            DispatchQueue.global(qos: .utility).async { [weak self, onEvent, logger] in
                let parsed: AgentHookEvent? = autoreleasepool {
                    guard let data = Self.readAll(from: client, deadline: deadline),
                          var event = AgentHookEvent(forwarded: data) else {
                        return nil
                    }
                    // Agents name a session a little after it starts, and the title can be renamed later
                    if event.sessionTitle == nil, Self.titleEvents.contains(event.kind) {
                        event.sessionTitle = Self.title(of: event)
                    }
                    return event
                }

                let stopped: Bool
                if let self {
                    self.stateLock.lock()
                    self.activeClientFDs.remove(client)
                    stopped = self.isStopped
                    self.stateLock.unlock()
                } else {
                    stopped = true
                }

                guard !stopped, let event = parsed else {
                    if !stopped { logger.debug("Ignored an unreadable hook event") }
                    Darwin.close(client)
                    return
                }
                // Keep the connection only while there's something the island can answer
                if event.canReply, event.kind == .permissionRequest, event.questions != nil || event.permission != nil {
                    onEvent(event, AgentHookReply(fd: client))
                } else {
                    Darwin.close(client)
                    onEvent(event, nil)
                }
            }
        }
    }

    private static func title(of event: AgentHookEvent) -> String? {
        switch event.agent {
        case .claude:
            return event.transcriptPath.flatMap { ClaudeTranscript.title(at: URL(fileURLWithPath: $0)) }
        case .codex:
            return CodexSessionIndex.title(forSession: event.sessionID, in: CodexSessionIndex.indexURL(forTranscript: event.transcriptPath))
        case .zcode, .gemini, .cursor, .custom:
            // ZCode's transcript_path holds only the latest message; Gemini/Cursor use different formats
            return nil
        }
    }

    private static func readAll(from fd: Int32, deadline: Date) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return nil }
            let slice = min(remaining, 2.0)
            let secs = Int(slice)
            let usecs = Int32((slice - Double(secs)) * 1_000_000)
            var timeout = timeval(tv_sec: secs, tv_usec: max(usecs, 1_000))
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            let count = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if count == 0 { return data }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            data.append(buffer, count: count)
            if data.count > maxEventSize { return nil }
        }
    }
}
