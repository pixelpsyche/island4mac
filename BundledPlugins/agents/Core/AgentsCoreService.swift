import Foundation
import Combine

/// Clean, UI-framework-free entry point that wires `AgentHookServer`, `AgentHookInstaller`,
/// `AgentAlertSound`, and `AgentSessionStore` together.
///
/// Can be driven either inside the standalone `AgentsPlugin` process OR directly in-process
/// inside `island4mac` without spawning a child process or importing `IslandKit`.
@MainActor
final class AgentsCoreService {
    static let shared = AgentsCoreService()

    let store: AgentSessionStore
    private(set) var isRunning = false
    var socketURL: URL? { server?.socketURL }

    private var server: AgentHookServer?
    private var changes: AnyCancellable?
    private var promptsSettled: AnyCancellable?

    init(store: AgentSessionStore? = nil) {
        self.store = store ?? .shared
    }

    isolated deinit {
        stop()
    }

    /// Starts listening for hook events on `socketURL` (or `ISLAND_AGENTS_SOCKET`, or the app's
    /// standard Application Support socket) and wires status/prompt callbacks.
    func start(
        socketURL: URL? = nil,
        refreshInstalledHooks: Bool = true,
        soundsOn: @escaping () -> Bool = { true },
        onPrompt: ((AgentPrompt) -> Void)? = nil,
        onStateChange: (() -> Void)? = nil,
        onAllPromptsSettled: (() -> Void)? = nil,
        onError: ((Error) -> Void)? = nil
    ) {
        if isRunning { stop() }

        let envSocket = ProcessInfo.processInfo.environment["ISLAND_AGENTS_SOCKET"].map { URL(fileURLWithPath: $0) }
        let resolvedSocket = socketURL ?? envSocket ?? AgentHookInstaller.standard(.claude).socketURL
        if refreshInstalledHooks, socketURL == nil, envSocket == nil {
            AgentHookInstaller.all.forEach { $0.refreshIfInstalled() }
        }

        let hookServer = AgentHookServer(socketURL: resolvedSocket) { [weak self] event, reply in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isRunning else {
                        reply?.close()
                        return
                    }
                    self.store.apply(event, reply: reply)
                }
            }
        }
        server = hookServer

        do {
            try hookServer.start()
            isRunning = true
        } catch {
            server = nil
            onError?(error)
            return
        }

        store.onStatusChange = { session, previous in
            if soundsOn() { AgentAlertSound.play(for: session, previous: previous) }
        }
        store.onPrompt = onPrompt
        store.startPruning()

        if let onStateChange {
            changes = store.objectWillChange.sink { _ in onStateChange() }
        }
        if let onAllPromptsSettled {
            promptsSettled = store.$pendingPrompts
                .map(\.isEmpty)
                .removeDuplicates()
                .dropFirst()
                .sink { noneLeft in if noneLeft { onAllPromptsSettled() } }
        }
    }

    /// Stops the Unix socket server, cancels pruning timers, releases waiting replies, and unsubscribes sinks.
    func stop() {
        server?.stop()
        server = nil
        isRunning = false
        store.stopPruning()
        store.cancelAllPendingReplies()
        store.onStatusChange = nil
        store.onPrompt = nil
        changes?.cancel()
        changes = nil
        promptsSettled?.cancel()
        promptsSettled = nil
    }
}
