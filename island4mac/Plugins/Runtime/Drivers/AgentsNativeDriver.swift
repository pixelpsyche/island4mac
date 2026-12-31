import Foundation

/// In-process native driver for the bundled Agents plugin.
/// Drives `AgentsCoreService` (Claude Code, Codex, ZCode, Gemini CLI, Cursor, and custom CLI hooks)
/// directly inside `island4mac` with zero child-process overhead and zero idle timers when no sessions exist.
@MainActor
final class AgentsNativeDriver: NativePluginDriver {
    private struct ConnectionNote: Equatable {
        let text: String
        let isError: Bool
    }

    private var context: NativePluginContext?
    private var sounds = true
    private var besideNotch = true
    private var openIsland = true
    private var isVisible = false
    private var isSuspended = false

    private var picked: [String: [String]] = [:]
    private var questionIndex: [String: Int] = [:]
    private var note: ConnectionNote?
    private var tickTimer: Timer?
    private var tickInterval: TimeInterval = 0

    deinit {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private var store: AgentSessionStore { AgentsCoreService.shared.store }

    func start(context: NativePluginContext) {
        self.context = context
        self.isVisible = context.isVisible
        self.isSuspended = context.isSuspended
        applyPreferences(context.initialPreferences)

        AgentsCoreService.shared.start(
            soundsOn: { [weak self] in self?.sounds ?? true },
            onPrompt: { [weak self] prompt in
                guard let self, let ctx = self.context else { return }
                ctx.emit(.popup(PluginPopup(
                    symbol: prompt.isQuestion ? "questionmark.bubble.fill" : "hand.raised.fill",
                    text: prompt.isQuestion ? "\(prompt.agentShortName) is asking you" : "\(prompt.agentShortName) needs permission",
                    seconds: 4
                )))
                if self.openIsland {
                    ctx.emit(.open(hold: true))
                }
            },
            onStateChange: { [weak self] in
                self?.emitContent()
                self?.updateTickTimer()
            },
            onAllPromptsSettled: { [weak self] in
                self?.context?.emit(.close)
            },
            onError: { error in
                fputs("AgentsNativeDriver: hook socket error: \(error)\n", stderr)
            }
        )

        emitContent()
        updateTickTimer()
    }

    func stop() {
        invalidateTickTimer()
        AgentsCoreService.shared.stop()
        picked.removeAll(keepingCapacity: false)
        questionIndex.removeAll(keepingCapacity: false)
        note = nil
        context = nil
        isVisible = false
        isSuspended = false
    }

    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        invalidateTickTimer()
    }

    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        emitContent()
        updateTickTimer()
    }

    func handle(_ event: PluginEvent) {
        switch event {
        case .preferences(let values):
            applyPreferences(values)
            emitContent()
            updateTickTimer()
        case .visible(let visible):
            isVisible = visible
            if visible { emitContent() }
            updateTickTimer()
        case .action(let id):
            handleAction(id)
        case .submit(let id, let text):
            handleSubmit(id: id, text: text)
        case .wake, .drop, .control, .seek, .sudo:
            break
        }
    }

    // MARK: - Preferences

    private func applyPreferences(_ values: [String: PluginPreferenceValue]) {
        if case .bool(let v)? = values["sounds"] { sounds = v }
        if case .bool(let v)? = values["besideNotch"] { besideNotch = v }
        if case .bool(let v)? = values["openIsland"] { openIsland = v }
    }

    // MARK: - Actions & Submit

    private func handleAction(_ id: String) {
        if id == "clear-finished" {
            for session in store.sessions where session.hasEnded || session.status == .done || session.status == .failed {
                store.archive(session.id)
            }
            return
        }
        if id == "connect-all" {
            let missing = AgentHookInstaller.all.filter { $0.isAgentPresent && !$0.isInstalled }
            var errors: [String] = []
            var connectedCodex = false
            for installer in missing {
                do {
                    try installer.install()
                    if installer.agent == .codex { connectedCodex = true }
                } catch {
                    errors.append("\(installer.agent.shortName): \(error.localizedDescription)")
                }
            }
            if !errors.isEmpty {
                note = ConnectionNote(text: errors.joined(separator: " · "), isError: true)
            } else if connectedCodex {
                note = ConnectionNote(text: "In Codex, run /hooks and trust the new hooks", isError: false)
            } else {
                note = nil
            }
            emitContent()
            return
        }
        if id.hasPrefix("focus:") {
            let sid = String(id.dropFirst("focus:".count))
            if let session = store.sessions.first(where: { $0.id == sid }) {
                TerminalFocuser.focus(session.terminal)
            }
            return
        }
        if id.hasPrefix("archive:") {
            let sid = String(id.dropFirst("archive:".count))
            store.archive(sid)
            return
        }
        if id.hasPrefix("connect:") {
            let raw = String(id.dropFirst("connect:".count))
            if let kind = AgentKind(rawValue: raw) {
                toggleAgent(AgentHookInstaller.standard(kind), connect: true)
            }
            return
        }
        if id.hasPrefix("disconnect:") {
            let raw = String(id.dropFirst("disconnect:".count))
            if let kind = AgentKind(rawValue: raw) {
                toggleAgent(AgentHookInstaller.standard(kind), connect: false)
            }
            return
        }
        guard let prompt = store.pendingPrompts.first else { return }
        let key = prompt.id.uuidString

        if id == "prompt-deny:\(key)" {
            store.deny(prompt.id)
        } else if id == "prompt-allow:\(key)" {
            store.allow(prompt.id)
        } else if id == "prompt-always:\(key)" {
            store.allow(prompt.id, always: true)
        } else if id == "prompt-terminal:\(key)" {
            if let session = store.sessions.first(where: { $0.id == prompt.sessionID }) {
                TerminalFocuser.focus(session.terminal)
            }
            store.dismissPrompt(prompt.id)
        } else if id == "prompt-advance:\(key)" {
            if case .question(let questions) = prompt.kind {
                advanceQuestion(prompt: prompt, questions: questions)
            }
        } else if id.hasPrefix("opt:\(key):"), case .question(let questions) = prompt.kind {
            let rest = id.dropFirst("opt:\(key):".count)
            let parts = rest.split(separator: ":", maxSplits: 1)
            if parts.count == 2,
               let qIdx = Int(parts[0]),
               let optIdx = Int(parts[1]),
               qIdx < questions.count,
               optIdx < questions[qIdx].options.count {
                let item = questions[qIdx]
                let label = item.options[optIdx].label
                pickOption(prompt: prompt, questions: questions, item: item, label: label)
            }
        }
    }

    private func handleSubmit(id: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let prompt = store.pendingPrompts.first else { return }
        let key = prompt.id.uuidString
        if id == "note-\(key)" {
            store.deny(prompt.id, note: trimmed)
        } else if id.hasPrefix("own-\(key)-"), case .question(let questions) = prompt.kind {
            let idx = questionIndex[key] ?? 0
            guard idx < questions.count else { return }
            let item = questions[idx]
            let qKey = "\(key)|\(item.text)"
            let current = picked[qKey] ?? []
            picked[qKey] = item.allowsMultipleSelection ? current + [trimmed] : [trimmed]
            advanceQuestion(prompt: prompt, questions: questions)
        }
    }

    private func toggleAgent(_ installer: AgentHookInstaller, connect: Bool) {
        do {
            if connect { try installer.install() } else { try installer.uninstall() }
            note = connect && installer.agent == .codex
                ? ConnectionNote(text: "In Codex, run /hooks and trust the new hooks", isError: false)
                : nil
        } catch {
            note = ConnectionNote(text: error.localizedDescription, isError: true)
        }
        emitContent()
    }

    private func pickOption(prompt: AgentPrompt, questions: [AgentQuestion], item: AgentQuestion, label: String) {
        let key = prompt.id.uuidString
        let qKey = "\(key)|\(item.text)"
        var current = picked[qKey] ?? []
        if item.allowsMultipleSelection {
            if let pos = current.firstIndex(of: label) { current.remove(at: pos) } else { current.append(label) }
            picked[qKey] = current
            emitContent()
        } else {
            picked[qKey] = [label]
            advanceQuestion(prompt: prompt, questions: questions)
        }
    }

    private func advanceQuestion(prompt: AgentPrompt, questions: [AgentQuestion]) {
        let key = prompt.id.uuidString
        let idx = questionIndex[key] ?? 0
        guard idx < questions.count else { return }
        let item = questions[idx]
        guard let chosen = picked["\(key)|\(item.text)"], !chosen.isEmpty else { return }
        if idx < questions.count - 1 {
            questionIndex[key] = idx + 1
            emitContent()
            return
        }
        var answers: [String: String] = [:]
        for question in questions {
            guard let labels = picked["\(key)|\(question.text)"], !labels.isEmpty else { return }
            answers[question.text] = labels.joined(separator: ", ")
        }
        store.answer(prompt.id, with: answers)
        picked = picked.filter { !$0.key.hasPrefix(key) }
        questionIndex[key] = nil
        emitContent()
    }

    // MARK: - Rendering

    private func prunePromptUIState() {
        let activeKeys = Set(store.pendingPrompts.map { $0.id.uuidString })
        if activeKeys.isEmpty {
            if !picked.isEmpty { picked.removeAll(keepingCapacity: false) }
            if !questionIndex.isEmpty { questionIndex.removeAll(keepingCapacity: false) }
        } else {
            picked = picked.filter { key, _ in
                guard let promptKey = key.split(separator: "|", maxSplits: 1).first else { return false }
                return activeKeys.contains(String(promptKey))
            }
            questionIndex = questionIndex.filter { activeKeys.contains($0.key) }
        }
    }

    private func emitContent() {
        guard let context else { return }
        prunePromptUIState()
        let now = Date()

        // 1. Compact notch region
        if besideNotch, let session = store.liveSession {
            let others = store.activeSessionCount - (session.isActive ? 1 : 0)
            let project = others > 0 ? "\(session.projectName) +\(others)" : session.projectName
            let text = "\(project) · \(session.compactStatusText(at: now))"
            context.emit(.compact(PluginCompact(
                symbol: Self.symbol(for: session),
                text: text,
                progress: nil,
                until: nil,
                total: nil,
                image: nil,
                state: Self.state(of: session)
            )))
        } else {
            context.emit(.clear(.compact))
        }

        // 2. Expanded tab rows / buttons / input
        var rows: [PluginRow] = []
        var buttons: [PluginButton] = []
        var input: PluginInput?

        if let prompt = store.pendingPrompts.first {
            buildPromptUI(prompt: prompt, now: now, rows: &rows, buttons: &buttons, input: &input)
        } else if store.sessions.isEmpty {
            let connected = AgentHookInstaller.all.filter { $0.isAgentPresent && $0.isInstalled }
            rows.append(Self.row(
                title: connected.isEmpty ? "No agent is connected" : "No agent sessions",
                subtitle: connected.isEmpty
                    ? "Connect one to see its sessions here and answer its questions"
                    : "Sessions show up here once you send an agent a prompt",
                symbol: "terminal"
            ))
            appendConnectionRows(to: &rows, buttons: &buttons)
        } else {
            for session in store.sessions {
                rows.append(Self.row(
                    id: "focus:\(session.id)",
                    title: "\(session.projectName) · \(session.displayTitle ?? session.agentDisplayName)",
                    subtitle: Self.subtitle(for: session),
                    symbol: Self.symbol(for: session),
                    actions: [PluginRowAction(id: "archive:\(session.id)", title: "Remove from the list", symbol: "archivebox")],
                    state: Self.state(of: session),
                    detail: Self.detail(for: session, at: now)
                ))
            }
            if store.sessions.contains(where: { $0.hasEnded || $0.status == .done || $0.status == .failed }) {
                buttons.append(PluginButton(id: "clear-finished", title: "Clear finished", symbol: "archivebox", confirm: nil))
            }
            appendConnectionRows(to: &rows, buttons: &buttons)
        }

        if rows.isEmpty { context.emit(.clear(.list)) } else { context.emit(.list(rows)) }
        if buttons.isEmpty { context.emit(.clear(.buttons)) } else { context.emit(.buttons(buttons)) }
        if let input { context.emit(.input(input)) } else { context.emit(.clear(.input)) }
    }

    private func buildPromptUI(
        prompt: AgentPrompt,
        now: Date,
        rows: inout [PluginRow],
        buttons: inout [PluginButton],
        input: inout PluginInput?
    ) {
        let key = prompt.id.uuidString
        let session = store.sessions.first { $0.id == prompt.sessionID }
        let project = session?.projectName ?? prompt.agentLabel ?? prompt.agent.displayName
        let count = store.pendingPrompts.count
        let queue = count > 1 ? " · 1 of \(count)" : ""
        let waiting = AgentSession.formatAge(now.timeIntervalSince(prompt.askedAt))

        switch prompt.kind {
        case .permission(let permission):
            rows.append(Self.row(
                title: "\(project) · \(prompt.agentShortName) needs permission\(queue)",
                subtitle: session?.displayTitle,
                symbol: "hand.raised.fill",
                state: .attention,
                detail: waiting
            ))
            rows.append(Self.row(
                title: permission.summary,
                subtitle: permission.detail.flatMap { $0 == permission.summary ? nil : $0 },
                symbol: "terminal"
            ))
            if prompt.canAnswer {
                if let always = permission.alwaysAllowDescription {
                    rows.append(Self.row(title: "Always allow adds \(always)", symbol: "info.circle"))
                }
                input = PluginInput(id: "note-\(key)", placeholder: "Or tell \(prompt.agentShortName) what to do instead, then Return", text: nil)
                buttons.append(PluginButton(id: "prompt-deny:\(key)", title: "Deny", symbol: "xmark", confirm: nil))
                if permission.alwaysAllowDescription != nil {
                    buttons.append(PluginButton(id: "prompt-always:\(key)", title: "Always allow", symbol: "checkmark.seal", confirm: nil))
                }
                buttons.append(PluginButton(id: "prompt-allow:\(key)", title: "Allow", symbol: "checkmark", confirm: nil))
            } else {
                rows.append(Self.terminalOnlyRow())
            }

        case .question(let questions):
            rows.append(Self.row(
                title: "\(project) · \(prompt.agentShortName) is asking you\(queue)",
                subtitle: session?.displayTitle,
                symbol: "questionmark.bubble.fill",
                state: .attention,
                detail: waiting
            ))
            let idx = questionIndex[key] ?? 0
            if prompt.canAnswer, idx < questions.count {
                let item = questions[idx]
                let qKey = "\(key)|\(item.text)"
                let chosen = picked[qKey] ?? []
                let sub = [item.header, questions.count > 1 ? "Question \(idx + 1) of \(questions.count)" : nil]
                    .compactMap { $0 }.joined(separator: " · ")
                rows.append(Self.row(
                    title: item.text,
                    subtitle: sub.isEmpty ? nil : sub,
                    symbol: "text.bubble",
                    detail: questions.count > 1 ? "\(idx + 1)/\(questions.count)" : nil
                ))
                for (optIdx, option) in item.options.enumerated() {
                    let isPicked = chosen.contains(option.label)
                    let sym = item.allowsMultipleSelection
                        ? (isPicked ? "checkmark.square.fill" : "square")
                        : (isPicked ? "largecircle.fill.circle" : "circle")
                    rows.append(Self.row(
                        id: "opt:\(key):\(idx):\(optIdx)",
                        title: option.label,
                        subtitle: option.description,
                        symbol: sym
                    ))
                }
                input = PluginInput(
                    id: "own-\(key)-\(idx)",
                    placeholder: item.options.isEmpty ? "Your answer, then Return" : "Other, then Return",
                    text: nil
                )
                if item.allowsMultipleSelection || questions.count > 1 {
                    let isLast = idx >= questions.count - 1
                    buttons.append(PluginButton(
                        id: "prompt-advance:\(key)",
                        title: isLast ? "Submit" : "Next",
                        symbol: isLast ? "paperplane" : "chevron.right",
                        confirm: nil
                    ))
                }
            } else {
                for item in questions {
                    rows.append(Self.row(title: item.text, subtitle: item.header, symbol: "text.bubble"))
                }
                rows.append(Self.terminalOnlyRow())
            }
        }

        buttons.append(PluginButton(id: "prompt-terminal:\(key)", title: "Answer in terminal", symbol: "terminal", confirm: nil))
    }

    private func appendConnectionRows(to rows: inout [PluginRow], buttons: inout [PluginButton]) {
        let installers = AgentHookInstaller.all.filter(\.isAgentPresent)
        let unconnected = installers.filter { !$0.isInstalled }
        if unconnected.count >= 2 {
            buttons.append(PluginButton(
                id: "connect-all",
                title: "Connect all detected (\(unconnected.count))",
                symbol: "bolt.horizontal.circle",
                confirm: nil
            ))
        }
        for installer in installers {
            let connected = installer.isInstalled
            rows.append(Self.row(
                id: connected ? nil : "connect:\(installer.agent.rawValue)",
                title: installer.agent.displayName,
                subtitle: connected ? "Connected" : "Adds hooks to its config file (backed up first)",
                symbol: connected ? "checkmark.circle.fill" : "circle",
                actions: connected
                    ? [PluginRowAction(id: "disconnect:\(installer.agent.rawValue)", title: "Disconnect", symbol: "minus.circle")]
                    : nil,
                state: connected ? .done : nil
            ))
        }
        if let note {
            rows.append(Self.row(
                title: note.text,
                symbol: note.isError ? "exclamationmark.triangle.fill" : "info.circle",
                state: note.isError ? .failed : nil
            ))
        }
    }

    // MARK: - Dynamic Tick Timer (Zero CPU when idle)

    private func updateTickTimer() {
        let desired: TimeInterval
        if isSuspended || store.sessions.isEmpty {
            desired = 0
        } else if store.sessions.contains(where: \.isActive) {
            desired = isVisible ? 1 : 60
        } else if isVisible {
            desired = 60
        } else {
            desired = 0
        }

        guard desired > 0 else {
            invalidateTickTimer()
            return
        }
        if tickTimer != nil, tickInterval == desired { return }
        invalidateTickTimer()
        tickInterval = desired
        let timer = Timer(timeInterval: desired, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.emitContent() }
        }
        timer.tolerance = desired >= 60 ? 5 : 0.25
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func invalidateTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
        tickInterval = 0
    }

    // MARK: - Display Helpers

    private static func row(
        id: String? = nil,
        title: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        actions: [PluginRowAction]? = nil,
        state: PluginItemState? = nil,
        detail: String? = nil
    ) -> PluginRow {
        PluginRow(
            id: id,
            title: title,
            subtitle: subtitle,
            symbol: symbol,
            image: nil,
            actions: actions,
            state: state,
            detail: detail,
            kind: .row,
            progress: nil,
            toggle: nil
        )
    }

    private static func state(of session: AgentSession) -> PluginItemState? {
        switch session.status {
        case .working, .compacting: return .working
        case .needsPermission: return .attention
        case .done: return .done
        case .failed: return .failed
        case .idle: return nil
        }
    }

    private static func symbol(for session: AgentSession) -> String {
        switch session.status {
        case .working, .compacting: return "ellipsis.circle"
        case .needsPermission: return session.isAsking ? "questionmark.bubble.fill" : "hand.raised.fill"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .idle: return "circle.dotted"
        }
    }

    private static func subtitle(for session: AgentSession) -> String {
        var lines = [session.isActive ? session.statusLineText : session.statusText]
        if let prompt = session.prompt { lines.append("You: \(prompt)") }
        if (session.status == .done || session.status == .failed), let message = session.message, !message.isEmpty {
            lines.append(message)
        } else if !session.tasks.isEmpty {
            let current = session.currentTask.map { " · \($0.title)" } ?? ""
            lines.append("Tasks \(session.completedTaskCount)/\(session.tasks.count)\(current)")
        }
        return lines.joined(separator: "\n")
    }

    private static func detail(for session: AgentSession, at now: Date) -> String {
        let time = session.isActive
            ? session.elapsed(at: now).map(AgentSession.formatDuration) ?? AgentSession.formatAge(now.timeIntervalSince(session.updatedAt))
            : AgentSession.formatAge(now.timeIntervalSince(session.updatedAt))
        return "\(session.agentShortName) · \(time)"
    }

    private static func terminalOnlyRow() -> PluginRow {
        row(
            title: "Answer this one in the terminal",
            subtitle: "The session started before the island could answer for it",
            symbol: "info.circle"
        )
    }
}
