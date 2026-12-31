import AppKit
import Foundation

/// Tactile feedback for non-click island interactions (two-finger swipe, hover-to-open, file drop snap).
/// Click actions intentionally skip synthetic haptics so Force Touch trackpads never double-buzz.
@MainActor
enum Haptics {
    /// Minimum spacing between haptic pulses so rapid gestures or hovers never stutter-buzz.
    nonisolated static let cooldown: TimeInterval = 0.18

    private static var lastPerformed: TimeInterval?

    /// Pure gating rule for whether a haptic pulse should fire at `now`.
    nonisolated static func shouldPerform(
        enabled: Bool,
        now: TimeInterval,
        lastPerformed: TimeInterval?,
        cooldown: TimeInterval = Self.cooldown
    ) -> Bool {
        guard enabled else { return false }
        guard let lastPerformed else { return true }
        return now >= lastPerformed + max(0, cooldown)
    }

    /// Subtle pulse for non-click open/close transitions (two-finger swipe open/close, hover-to-open).
    static func islandTransition() {
        perform(.levelChange)
    }

    /// Alignment snap pulse when dragging a file onto the island drop target.
    static func dropSnap() {
        perform(.alignment)
    }

    private static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        let now = ProcessInfo.processInfo.systemUptime
        let enabled = SettingsDefaults.shared.get(SettingsDefaults.enableHaptics)
        guard shouldPerform(enabled: enabled, now: now, lastPerformed: lastPerformed, cooldown: cooldown) else {
            return
        }
        lastPerformed = now
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .default)
    }
}
