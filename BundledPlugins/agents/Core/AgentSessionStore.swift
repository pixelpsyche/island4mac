import Foundation
import Combine

/// A coding agent session as the island shows it
struct AgentSession: Identifiable, Equatable {
    enum Status: Equatable {
        /// Started, waiting for a prompt
        case idle
        case working
        case needsPermission
        case compacting
        case done
        case failed
    }

    let id: String
    var agent: AgentKind = .claude
    /// Optional label for `custom` agents (e.g. "Antigravity", "OpenCode", "Aider")
    var agentLabel: String?
    var cwd = ""
    var status: Status = .idle
    /// The agent's title for the session (from /rename, the agent's app or the model itself)
    var title: String?
    /// Stands in for the title until the agent has named the session
    var firstPrompt: String?
    /// Your latest prompt
    var prompt: String?
    /// What the agent is doing now, e.g. "Bash · Run the tests"
    var activity: String?
    /// The permission prompt, the agent's final reply or the error, depending on `status`
    var message: String?
    var tasks: [AgentTask] = []
    var runningSubagents = 0
    var turnStartedAt: Date?
    var finishedAt: Date?
    var updatedAt: Date
    var agentPID: pid_t?
    var terminal = AgentTerminal()
    /// The session has ended; it stays only while its finished turn is still on show
    var hasEnded = false {
        didSet {
            if hasEnded {
                tasks = []
                prompt = nil
                activity = nil
            }
        }
    }
    /// Waiting for you to answer an agent's question (AskUserQuestion) rather than to allow a tool
    var isAsking = false

    /// Time of the event that last set `status`, so a late event can't undo a newer one
    private var statusChangedAt = Date.distantPast
    /// The tool call waiting for permission; other tool calls finishing don't clear the prompt
    private var pendingPermissionToolUseID: String?

    init(id: String, updatedAt: Date) {
        self.id = id
        self.updatedAt = updatedAt
    }

    var agentDisplayName: String { agentLabel ?? agent.displayName }
    var agentShortName: String { agentLabel ?? agent.shortName }

    var projectName: String {
        cwd.isEmpty ? agentDisplayName : URL(fileURLWithPath: cwd).lastPathComponent
    }

    var displayTitle: String? { title ?? firstPrompt }

    var isActive: Bool { status == .working || status == .needsPermission || status == .compacting }

    var completedTaskCount: Int { tasks.filter(\.isCompleted).count }

    /// The task the agent is on: the one marked in progress, or else the first one left
    var currentTask: AgentTask? {
        tasks.first(where: \.isActive) ?? tasks.first { !$0.isCompleted }
    }

    /// How long the current (or last) turn has run
    func elapsed(at now: Date) -> TimeInterval? {
        guard let turnStartedAt else { return nil }
        return max(0, (finishedAt ?? now).timeIntervalSince(turnStartedAt))
    }

    mutating func apply(_ event: AgentHookEvent, now: Date) {
        updatedAt = now
        agent = event.agent
        if let label = event.agentLabel, !label.isEmpty {
            agentLabel = AgentHookEvent.truncate(label, limit: AgentHookEvent.maxAgentLabelLength)
        }
        if let cwd = event.cwd, !cwd.isEmpty { self.cwd = cwd }
        if let pid = event.agentPID { agentPID = pid }
        if event.terminal != AgentTerminal() { terminal = event.terminal }
        if let sessionTitle = event.sessionTitle {
            title = AgentHookEvent.truncate(sessionTitle, limit: AgentHookEvent.maxLineLength)
        }

        let isLatest = event.time >= statusChangedAt
        func setStatus(_ newStatus: Status) {
            guard isLatest else { return }
            status = newStatus
            statusChangedAt = event.time
            if newStatus != .needsPermission { isAsking = false }
        }

        switch event.kind {
        case .sessionStart:
            if event.source == "clear" {
                title = event.sessionTitle.map { AgentHookEvent.truncate($0, limit: AgentHookEvent.maxLineLength) }
                firstPrompt = nil
                prompt = nil
                activity = nil
                message = nil
                tasks = []
                turnStartedAt = nil
                finishedAt = nil
            }
            // After a compaction the session carries on with what it was doing
            if event.source != "compact" { setStatus(.idle) }

        case .userPromptSubmit:
            guard isLatest else { return }
            setStatus(.working)
            let boundedPrompt = event.prompt.map { AgentHookEvent.truncate($0) }
            prompt = boundedPrompt
            if firstPrompt == nil { firstPrompt = boundedPrompt }
            activity = nil
            message = nil
            pendingPermissionToolUseID = nil
            turnStartedAt = event.time
            finishedAt = nil
            // A finished task list belongs to the previous piece of work
            if !tasks.isEmpty && tasks.allSatisfy(\.isCompleted) { tasks = [] }

        case .preToolUse:
            if let todos = event.todos { tasks = Array(todos.prefix(AgentHookEvent.maxTasks)) }
            guard isLatest, status != .needsPermission else { return }
            setStatus(.working)
            activity = event.toolActivity.map { AgentHookEvent.truncate($0) }
            if let eventMessage = event.message {
                message = AgentHookEvent.truncate(eventMessage)
            }
            startTurnIfNeeded(at: event.time)

        case .permissionRequest:
            setStatus(.needsPermission)
            guard isLatest else { return }
            pendingPermissionToolUseID = event.toolUseID
            // An agent's question is a permission request too: its dialog is how you answer
            isAsking = event.toolName == AgentHookEvent.askUserQuestionTool
            activity = isAsking ? nil : event.toolActivity.map { AgentHookEvent.truncate($0) }
            let rawMessage = isAsking
                ? event.questions?.first?.text
                : (event.toolName.map { "Allow \($0)?" } ?? event.permission?.summary)
            message = rawMessage.map { AgentHookEvent.truncate($0) }
            startTurnIfNeeded(at: event.time)

        case .notification:
            // The permission prompt also arrives as PermissionRequest; this covers older Claude Code versions
            guard event.notificationType == "permission_prompt", status != .needsPermission else { return }
            setStatus(.needsPermission)
            if isLatest { message = event.message.map { AgentHookEvent.truncate($0) } }

        case .postToolUse, .postToolUseFailure, .permissionDenied:
            guard status == .needsPermission,
                  pendingPermissionToolUseID == nil || pendingPermissionToolUseID == event.toolUseID else { return }
            pendingPermissionToolUseID = nil
            setStatus(.working)
            if isLatest { message = nil }

        case .stop, .stopFailure:
            setStatus(event.kind == .stop ? .done : .failed)
            guard isLatest else { return }
            activity = nil
            message = event.message.map { AgentHookEvent.truncate($0) }
            pendingPermissionToolUseID = nil
            runningSubagents = 0
            finishedAt = event.time

        case .interrupt:
            // The turn was stopped and the session waits for the next prompt
            setStatus(.idle)
            guard isLatest else { return }
            activity = nil
            message = nil
            pendingPermissionToolUseID = nil
            runningSubagents = 0
            finishedAt = event.time

        case .subagentStart:
            runningSubagents += 1

        case .subagentStop:
            runningSubagents = max(0, runningSubagents - 1)

        case .taskCreated:
            guard let taskID = event.taskID,
                  !tasks.contains(where: { $0.id == taskID }),
                  tasks.count < AgentHookEvent.maxTasks else { return }
            let title = AgentHookEvent.truncate(event.taskDescription ?? "Task", limit: AgentHookEvent.maxLineLength)
            tasks.append(AgentTask(id: taskID, title: title, isCompleted: false))

        case .taskCompleted:
            guard let taskID = event.taskID else { return }
            if let index = tasks.firstIndex(where: { $0.id == taskID }) {
                tasks[index].isCompleted = true
                tasks[index].isActive = false
            } else if tasks.count < AgentHookEvent.maxTasks {
                let title = AgentHookEvent.truncate(event.taskDescription ?? "Task", limit: AgentHookEvent.maxLineLength)
                tasks.append(AgentTask(id: taskID, title: title, isCompleted: true))
            }

        case .preCompact:
            setStatus(.compacting)

        case .postCompact:
            // An automatic compaction happens mid-turn; /compact leaves the session waiting for a prompt
            setStatus(event.trigger == "auto" ? .working : .idle)

        case .sessionEnd:
            break
        }
    }

    /// The app may start in the middle of a turn
    private mutating func startTurnIfNeeded(at time: Date) {
        if turnStartedAt == nil || finishedAt != nil {
            turnStartedAt = time
            finishedAt = nil
        }
    }
}

/// Something an agent is waiting on you for: a question, or a tool call to allow
struct AgentPrompt: Identifiable, Equatable {
    enum Kind: Equatable {
        /// AskUserQuestion
        case question([AgentQuestion])
        case permission(AgentPermission)
    }

    let id = UUID()
    let sessionID: String
    let agent: AgentKind
    let agentLabel: String?
    let kind: Kind
    let askedAt: Date
    /// The hook is waiting for the island's reply; otherwise only the terminal can answer
    let canAnswer: Bool
    let toolName: String?
    /// Tells which tool call a later event is about
    let toolInputJSON: Data?

    init(
        sessionID: String,
        agent: AgentKind,
        agentLabel: String? = nil,
        kind: Kind,
        askedAt: Date,
        canAnswer: Bool,
        toolName: String?,
        toolInputJSON: Data?
    ) {
        self.sessionID = sessionID
        self.agent = agent
        self.agentLabel = agentLabel
        self.kind = kind
        self.askedAt = askedAt
        self.canAnswer = canAnswer
        self.toolName = toolName
        self.toolInputJSON = toolInputJSON
    }

    var agentShortName: String { agentLabel ?? agent.shortName }

    var isQuestion: Bool {
        if case .question = kind { return true }
        return false
    }
}

/// Agent sessions reported through island-claude-hook
@MainActor
final class AgentSessionStore: ObservableObject {
    static let shared = AgentSessionStore()

    /// Oldest first
    @Published private(set) var pendingPrompts: [AgentPrompt] = []
    /// The waiting hooks of the prompts the island can answer, with what to hand back to them
    private var replies: [UUID: PendingReply] = [:]
    /// Called when an agent asks you something, e.g. to open the island on it
    var onPrompt: ((AgentPrompt) -> Void)?

    private struct PendingReply {
        let reply: AgentHookReply
        let toolInput: Data?
        let permissionSuggestions: Data?
    }

    /// Most urgent first
    @Published private(set) var sessions: [AgentSession] = []
    /// The session the collapsed island shows beside the notch
    @Published private(set) var liveSession: AgentSession?

    /// How long a finished turn stays beside the notch
    static let finishedDisplayDuration: TimeInterval = 8
    /// Maximum number of retained sessions so long marathons never bloat memory
    static let maxRetainedSessions = 20
    /// Maximum number of queued prompts so floods never leak open socket fds or unbounded memory
    static let maxPendingPrompts = 20
    /// Sessions that have been quiet this long are dropped
    private let staleAfter: TimeInterval = 12 * 60 * 60

    private var liveRefreshTask: Task<Void, Never>?
    private var pruneTimer: Timer?
    private var pruningEnabled = false

    deinit {
        pruneTimer?.invalidate()
        pruneTimer = nil
        liveRefreshTask?.cancel()
        liveRefreshTask = nil
        for pending in replies.values {
            pending.reply.close()
        }
        replies.removeAll()
    }

    /// Called when a session's status changes, e.g. to play a sound when an agent needs you
    var onStatusChange: ((_ session: AgentSession, _ previous: AgentSession.Status?) -> Void)?

    /// Sessions working or waiting for you
    var activeSessionCount: Int { sessions.filter(\.isActive).count }

    /// Whether the periodic prune timer is currently armed (false whenever `sessions` is empty)
    var isPruningTimerActive: Bool { pruneTimer != nil }

    /// `reply` is the waiting hook's connection, when the island can answer the event's prompt
    func apply(_ event: AgentHookEvent, reply: AgentHookReply? = nil, now: Date = Date()) {
        var updated = sessions
        var changed: (session: AgentSession, previous: AgentSession.Status?)?
        if event.kind == .sessionEnd {
            // Headless runs exit right after their turn; let the finished turn show before the session goes
            if let index = updated.firstIndex(where: { $0.id == event.sessionID }),
               Self.isShowingFinishedTurn(updated[index], now: now) {
                updated[index].hasEnded = true
            } else {
                updated.removeAll { $0.id == event.sessionID }
            }
        } else if let index = updated.firstIndex(where: { $0.id == event.sessionID }) {
            let previous = updated[index].status
            updated[index].apply(event, now: now)
            if updated[index].status != previous { changed = (updated[index], previous) }
        } else {
            var session = AgentSession(id: event.sessionID, updatedAt: now)
            session.apply(event, now: now)
            updated.append(session)
            changed = (session, nil)
        }
        publish(updated, now: now)
        let prompt = updatePrompts(for: event, reply: reply)
        if let changed { onStatusChange?(changed.session, changed.previous) }
        if let prompt { onPrompt?(prompt) }
    }

    /// Sends your answers (question text → answer) to the waiting agent
    func answer(_ promptID: UUID, with answers: [String: String]) {
        respond(to: promptID, with: AgentHookEvent.answerOutput(toolInput: replies[promptID]?.toolInput, answers: answers))
    }

    /// Allows the tool call; `always` also adds the rules the agent suggested, like "don't ask again"
    func allow(_ promptID: UUID, always: Bool = false) {
        let suggestions = always ? replies[promptID]?.permissionSuggestions : nil
        respond(to: promptID, with: AgentHookEvent.allowOutput(permissionSuggestions: suggestions))
    }

    /// Turns the tool call down. With a note, the agent carries on with it; without one, the turn stops.
    func deny(_ promptID: UUID, note: String? = nil) {
        guard let prompt = pendingPrompts.first(where: { $0.id == promptID }), prompt.canAnswer else { return }
        respond(to: promptID, with: AgentHookEvent.denyOutput(note: note))
        if note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            // Claude Code stops the turn without telling its hooks, so the session would look busy
            apply(AgentHookEvent(kind: .interrupt, sessionID: prompt.sessionID, agent: prompt.agent, time: max(Date(), prompt.askedAt)))
        }
    }

    /// Leaves it to the agent's own prompt in the terminal
    func dismissPrompt(_ promptID: UUID) {
        removePrompts { $0.id == promptID }
    }

    /// Closes all waiting hook connections (e.g. during shutdown) without answering them
    func cancelAllPendingReplies() {
        for pending in replies.values {
            pending.reply.close()
        }
        replies.removeAll()
        pendingPrompts.removeAll()
    }

    private func respond(to promptID: UUID, with output: Data?) {
        if let pending = replies.removeValue(forKey: promptID) {
            if let output {
                pending.reply.send(output)
            } else {
                pending.reply.close()
            }
        }
        pendingPrompts.removeAll { $0.id == promptID }
    }

    private func updatePrompts(for event: AgentHookEvent, reply: AgentHookReply?) -> AgentPrompt? {
        if event.kind == .permissionRequest, let kind = Self.promptKind(of: event) {
            if case .question = kind {
                // One question at a time; a new one means the last is settled
                removePrompts { $0.sessionID == event.sessionID && $0.isQuestion }
            }
            let prompt = AgentPrompt(
                sessionID: event.sessionID,
                agent: event.agent,
                agentLabel: event.agentLabel,
                kind: kind,
                askedAt: event.time,
                canAnswer: reply != nil,
                toolName: event.toolName,
                toolInputJSON: event.toolInputJSON
            )
            while pendingPrompts.count >= Self.maxPendingPrompts {
                let evicted = pendingPrompts.removeFirst()
                replies.removeValue(forKey: evicted.id)?.reply.close()
            }
            if let reply {
                replies[prompt.id] = PendingReply(reply: reply, toolInput: event.toolInputJSON, permissionSuggestions: event.permissionSuggestionsJSON)
            }
            pendingPrompts.append(prompt)
            return prompt
        }
        // Never leave a hook waiting on something the island doesn't show
        reply?.close()
        settlePrompts(after: event)
        return nil
    }

    private static func promptKind(of event: AgentHookEvent) -> AgentPrompt.Kind? {
        if event.toolName == AgentHookEvent.askUserQuestionTool {
            return event.questions.map(AgentPrompt.Kind.question)
        }
        return event.permission.map(AgentPrompt.Kind.permission)
    }

    /// Drops what was answered or abandoned elsewhere: in the terminal, or by the turn ending
    private func settlePrompts(after event: AgentHookEvent) {
        // Hooks can run in the background, so an event from before a prompt can arrive after it
        let isEarlier = { (prompt: AgentPrompt) in prompt.sessionID == event.sessionID && prompt.askedAt <= event.time }
        switch event.kind {
        case .postToolUse, .postToolUseFailure, .permissionDenied:
            // The call went ahead or was turned down. A question comes back with the answers added to its
            // input, so it goes by the tool; a permission by the call's exact input, as several can wait at once.
            removePrompts { prompt in
                guard isEarlier(prompt), prompt.toolName == event.toolName else { return false }
                return prompt.isQuestion || prompt.toolInputJSON == event.toolInputJSON
            }
        case .userPromptSubmit, .stop, .stopFailure, .sessionStart, .sessionEnd, .interrupt:
            removePrompts(where: isEarlier)
        default:
            break
        }
    }

    /// Lets go of the prompts' waiting hooks, leaving them to the terminal
    private func removePrompts(where shouldRemove: (AgentPrompt) -> Bool) {
        let removed = pendingPrompts.filter(shouldRemove)
        guard !removed.isEmpty else { return }
        for prompt in removed {
            replies.removeValue(forKey: prompt.id)?.reply.close()
        }
        pendingPrompts.removeAll(where: shouldRemove)
    }

    /// Takes a session off the list; it comes back if its agent reports on it again
    func archive(_ sessionID: String) {
        publish(sessions.filter { $0.id != sessionID }, now: Date())
    }

    /// Enables automatic pruning of dead/stale sessions. The underlying timer only runs while
    /// at least one session is present, keeping idle CPU usage at zero.
    func startPruning() {
        pruningEnabled = true
        syncPruningTimer()
    }

    /// Disables automatic pruning and invalidates any running timer immediately
    func stopPruning() {
        pruningEnabled = false
        pruneTimer?.invalidate()
        pruneTimer = nil
        liveRefreshTask?.cancel()
        liveRefreshTask = nil
    }

    private func syncPruningTimer() {
        guard pruningEnabled, !sessions.isEmpty else {
            pruneTimer?.invalidate()
            pruneTimer = nil
            return
        }
        guard pruneTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        timer.tolerance = 5
        pruneTimer = timer
    }

    func prune(now: Date = Date(), isAlive: (pid_t) -> Bool = AgentSessionStore.processIsAlive) {
        let kept = sessions.filter { session in
            if let pid = session.agentPID, !isAlive(pid) { return false }
            return now.timeIntervalSince(session.updatedAt) < staleAfter
        }
        removePrompts { now.timeIntervalSince($0.askedAt) >= staleAfter }
        if kept.count != sessions.count {
            publish(kept, now: now)
        } else {
            syncPruningTimer()
        }
    }

    nonisolated static func processIsAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno != ESRCH
    }

    private func publish(_ updated: [AgentSession], now: Date) {
        var sorted = updated.sorted { lhs, rhs in
            let (left, right) = (Self.urgency(of: lhs), Self.urgency(of: rhs))
            return left != right ? left < right : lhs.updatedAt > rhs.updatedAt
        }
        if sorted.count > Self.maxRetainedSessions {
            sorted = Array(sorted.prefix(Self.maxRetainedSessions))
        }
        sessions = sorted
        // A prompt goes with its session (archived, ended, evicted, or its agent gone)
        let sessionIDs = Set(sessions.map(\.id))
        removePrompts { !sessionIDs.contains($0.sessionID) }
        refreshLiveSession(now: now)
        syncPruningTimer()
    }

    private func refreshLiveSession(now: Date = Date()) {
        if sessions.contains(where: { $0.hasEnded && !Self.isShowingFinishedTurn($0, now: now) }) {
            sessions.removeAll { $0.hasEnded && !Self.isShowingFinishedTurn($0, now: now) }
            syncPruningTimer()
        }
        let live = Self.liveSession(in: sessions, now: now)
        if live != liveSession {
            liveSession = live
        }

        // Look again when the next finished turn is due to leave the notch
        liveRefreshTask?.cancel()
        liveRefreshTask = nil
        let nextExpiry = sessions
            .compactMap { $0.finishedAt?.addingTimeInterval(Self.finishedDisplayDuration) }
            .filter { $0 > now }
            .min()
        if let nextExpiry {
            liveRefreshTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(nextExpiry.timeIntervalSince(now) + 0.05))
                guard !Task.isCancelled else { return }
                self?.refreshLiveSession()
            }
        }
    }

    /// Needs permission first, then a turn that just finished (it's only on show briefly), then working
    static func liveSession(in sessions: [AgentSession], now: Date) -> AgentSession? {
        func rank(_ session: AgentSession) -> Int? {
            switch session.status {
            case .needsPermission: return 0
            case .done, .failed: return isShowingFinishedTurn(session, now: now) ? 1 : nil
            case .working, .compacting: return 2
            case .idle: return nil
            }
        }
        return sessions
            .compactMap { session in rank(session).map { (session, $0) } }
            .min { lhs, rhs in lhs.1 != rhs.1 ? lhs.1 < rhs.1 : lhs.0.updatedAt > rhs.0.updatedAt }?
            .0
    }

    private static func isShowingFinishedTurn(_ session: AgentSession, now: Date) -> Bool {
        guard session.status == .done || session.status == .failed, let finishedAt = session.finishedAt else { return false }
        return now.timeIntervalSince(finishedAt) < finishedDisplayDuration
    }

    private static func urgency(of session: AgentSession) -> Int {
        switch session.status {
        case .needsPermission: return 0
        case .working, .compacting: return 1
        case .failed: return 2
        case .done: return 3
        case .idle: return 4
        }
    }
}
