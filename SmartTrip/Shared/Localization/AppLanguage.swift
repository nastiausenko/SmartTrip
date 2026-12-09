import Foundation
import Observation
import os

nonisolated enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case ukrainian = "uk"

    var id: String { rawValue }
    var nativeName: String { self == .ukrainian ? "Українська" : "English" }
    var locale: Locale { Locale(identifier: self == .ukrainian ? "uk_UA" : "en_US") }
}

@Observable
final nonisolated class AppLocalization: @unchecked Sendable {
    static let shared = AppLocalization()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storedLanguage: OSAllocatedUnfairLock<AppLanguage>
    var language: AppLanguage {
        get {
            access(keyPath: \.language)
            return storedLanguage.withLock { $0 }
        }
        set {
            withMutation(keyPath: \.language) {
                storedLanguage.withLock {
                    $0 = newValue
                    defaults.set(newValue.rawValue, forKey: Self.preferenceKey)
                }
            }
        }
    }

    static let preferenceKey = "appLanguage"
    var locale: Locale { language.locale }

    init(defaults: UserDefaults = .standard, preferredLanguages: [String] = Locale.preferredLanguages) {
        self.defaults = defaults
        let initial = defaults.string(forKey: Self.preferenceKey).flatMap(AppLanguage.init(rawValue:))
            ?? (preferredLanguages.first?.hasPrefix("uk") == true ? .ukrainian : .english)
        storedLanguage = OSAllocatedUnfairLock(initialState: initial)
    }
}

/// SwiftUI and Foundation strings resolve through the same observable language state.
nonisolated enum L10n {
    static var locale: Locale { AppLocalization.shared.locale }
    static var languageCode: String { AppLocalization.shared.language.rawValue }
    static func text(_ key: String) -> String {
        let bundle = Bundle.main.path(forResource: languageCode, ofType: "lproj")
            .flatMap(Bundle.init(path:)) ?? .main
        return bundle.localizedString(forKey: key, value: key, table: "Localizable")
    }

    static func format(_ key: String, _ arguments: String...) -> String {
        String(format: text(key), locale: locale, arguments: arguments.map { $0 as NSString })
    }

    static func countryName(_ name: String) -> String {
        guard let code = countryCodes[name.lowercased()] else {
            return name
        }
        return locale.localizedString(forRegionCode: code) ?? name
    }

    private static let countryCodes: [String: String] = {
        var result: [String: String] = [:]
        for region in Locale.Region.isoRegions {
            for locale in [Locale(identifier: "en_US"), Locale(identifier: "uk_UA"), Locale.current] {
                if let name = locale.localizedString(forRegionCode: region.identifier) {
                    result[name.lowercased()] = region.identifier
                }
            }
        }
        return result
    }()

    static func error(_ error: Error) -> String {
        if let error = error as? URLError {
            return text(
                error
                    .code == .timedOut ? "The request timed out. Please try again." :
                    "Couldn't connect. Check your internet connection and try again.",
            )
        }
        if let error = error as? LocalizedError, let description = error.errorDescription {
            return description
        }
        return text("Something went wrong. Please try again.")
    }

    static func count(_ key: String, _ count: Int) -> String {
        String(format: text(key), locale: locale, arguments: [Int64(count)])
    }
}
