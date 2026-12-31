import Foundation

extension AgentSession {
    var statusText: String {
        switch status {
        case .idle: return "Ready"
        case .working: return runningSubagents > 0 ? "Working · \(runningSubagents) subagents" : "Working"
        case .needsPermission: return isAsking ? "Has a question" : "Needs permission"
        case .compacting: return "Compacting"
        case .done: return "Done"
        case .failed: return "Failed"
        }
    }

    /// Short tool name extracted from `activity` (e.g., "Bash" from "Bash · Run tests")
    var compactToolName: String? {
        guard let activity, !activity.isEmpty else { return nil }
        let raw = activity.components(separatedBy: " · ").first ?? activity
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count > 16 ? String(trimmed.prefix(15)) + "…" : trimmed
    }

    /// Beside the notch: finished tasks out of all of them, otherwise how long the turn has run
    func progressText(at now: Date) -> String? {
        if !tasks.isEmpty { return "\(completedTaskCount)/\(tasks.count)" }
        return elapsed(at: now).map(Self.formatDuration)
    }

    /// Rich, concise status text beside the notch (active tool, waiting prompt, progress/duration)
    func compactStatusText(at now: Date) -> String {
        switch status {
        case .needsPermission:
            if isAsking { return "Question" }
            if let tool = compactToolName { return "Allow \(tool)" }
            return "Permission"
        case .compacting:
            if let elapsed = elapsed(at: now).map(Self.formatDuration) {
                return "Compacting \(elapsed)"
            }
            return "Compacting"
        case .working:
            let progress = progressText(at: now)
            if let tool = compactToolName, let progress {
                return "\(tool) \(progress)"
            }
            return toolOrFallback(tool: compactToolName, progress: progress)
        case .done:
            if let elapsed = elapsed(at: now).map(Self.formatDuration) {
                return "Done \(elapsed)"
            }
            return "Done"
        case .failed:
            return "Failed"
        case .idle:
            return "Ready"
        }
    }

    private func toolOrFallback(tool: String?, progress: String?) -> String {
        if let tool { return tool }
        if let progress { return progress }
        return statusText
    }

    /// The colored line under "You: …" while the agent works or waits
    var statusLineText: String {
        switch status {
        case .needsPermission:
            if isAsking { return "Waiting for your answer" }
            return ["Needs permission", activity].compactMap { $0 }.joined(separator: " · ")
        case .compacting:
            return "Compacting the conversation"
        default:
            let subagents = runningSubagents > 0 ? " · \(runningSubagents) subagents" : ""
            return (activity ?? "Working") + subagents
        }
    }

    /// How long ago, in the list: "now", "5m", "3h", "2d"
    nonisolated static func formatAge(_ seconds: TimeInterval) -> String {
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3600))h"
        default: return "\(Int(seconds / 86_400))d"
        }
    }

    nonisolated static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
