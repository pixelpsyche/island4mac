import XCTest
@testable import island4mac

@MainActor
final class HapticsAndThemeTests: XCTestCase {

    /// An isolated settings store backed by a throwaway defaults suite so tests never touch user defaults.
    private func makeSettings() -> (SettingsDefaults, UserDefaults) {
        let suiteName = "HapticsAndThemeTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }
        return (SettingsDefaults(defaults: defaults), defaults)
    }

    // MARK: - Default theme

    func testDefaultThemeIsGlass() {
        let (settings, _) = makeSettings()
        XCTAssertEqual(SettingsDefaults.islandTheme.defaultValue, IslandTheme.glass.rawValue)
        XCTAssertEqual(settings.resolveTheme(), .glass)
    }

    func testUnknownThemeRawValueFallsBackToGlass() {
        let (settings, defaults) = makeSettings()
        defaults.set("unknown-theme", forKey: SettingsDefaults.islandTheme.key)
        XCTAssertEqual(settings.resolveTheme(), .glass)
    }

    func testLegacyDefaultRawValueResolvesToStandard() {
        let (settings, defaults) = makeSettings()
        defaults.set("default", forKey: SettingsDefaults.islandTheme.key)
        XCTAssertEqual(IslandTheme.standard.rawValue, "default")
        XCTAssertEqual(settings.resolveTheme(), .standard)
    }

    func testGlassIsFirstInAllCases() {
        XCTAssertEqual(IslandTheme.allCases.first, .glass)
        XCTAssertEqual(IslandTheme.allCases, [.glass, .standard])
    }

    // MARK: - Haptics gating & cooldown

    func testHapticsDisabledNeverPerforms() {
        XCTAssertFalse(Haptics.shouldPerform(enabled: false, now: 10.0, lastPerformed: nil))
        XCTAssertFalse(Haptics.shouldPerform(enabled: false, now: 10.0, lastPerformed: 0.0, cooldown: 0.18))
    }

    func testHapticsEnabledPerformsWhenNoPreviousPulse() {
        XCTAssertTrue(Haptics.shouldPerform(enabled: true, now: 0.0, lastPerformed: nil))
        XCTAssertTrue(Haptics.shouldPerform(enabled: true, now: 42.0, lastPerformed: nil))
    }

    func testHapticsCooldownBlocksRapidRepeatsAndAllowsAfterElapsed() {
        let cooldown = Haptics.cooldown
        XCTAssertEqual(cooldown, 0.18, accuracy: 0.0001)

        // Immediately and just before cooldown elapses -> suppressed
        XCTAssertFalse(Haptics.shouldPerform(enabled: true, now: 10.0, lastPerformed: 10.0, cooldown: cooldown))
        XCTAssertFalse(Haptics.shouldPerform(enabled: true, now: 10.0 + cooldown - 0.001, lastPerformed: 10.0, cooldown: cooldown))
        XCTAssertFalse(Haptics.shouldPerform(enabled: true, now: 9.5, lastPerformed: 10.0, cooldown: cooldown))

        // At and after cooldown boundary -> allowed
        XCTAssertTrue(Haptics.shouldPerform(enabled: true, now: 10.0 + cooldown, lastPerformed: 10.0, cooldown: cooldown))
        XCTAssertTrue(Haptics.shouldPerform(enabled: true, now: 10.5, lastPerformed: 10.0, cooldown: cooldown))
    }
}
