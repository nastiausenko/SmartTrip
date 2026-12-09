@testable import SmartTrip
import XCTest

@MainActor
final class AppLocalizationTests: XCTestCase {
    func testSelectedLanguageSurvivesRelaunchAndOverridesSystemLanguage() throws {
        let suite = "AppLocalizationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = AppLocalization(defaults: defaults, preferredLanguages: ["uk-UA"])
        XCTAssertEqual(initial.language, .ukrainian)
        initial.language = .english
        let restored = AppLocalization(defaults: defaults, preferredLanguages: ["uk-UA"])
        XCTAssertEqual(restored.language, .english)
        restored.language = .ukrainian
        XCTAssertEqual(AppLocalization(defaults: defaults, preferredLanguages: ["en-US"]).language, .ukrainian)
    }

    func testUnsupportedStoredLanguageFallsBackToSupportedSystemLanguage() throws {
        let suite = "AppLocalizationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("fr", forKey: AppLocalization.preferenceKey)
        XCTAssertEqual(AppLocalization(defaults: defaults, preferredLanguages: ["uk-UA"]).language, .ukrainian)
        XCTAssertEqual(AppLocalization(defaults: defaults, preferredLanguages: ["de-DE"]).language, .english)
    }
}
