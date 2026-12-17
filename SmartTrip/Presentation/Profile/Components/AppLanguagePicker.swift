import SwiftUI

struct AppLanguagePicker: View {
    @Environment(AppLocalization.self) private var localization

    var body: some View {
        Picker(L10n.text("App language"), selection: Binding(
            get: { localization.language },
            set: { localization.language = $0 },
        )) {
            ForEach(AppLanguage.allCases) { language in
                Text(verbatim: language.nativeName).tag(language)
            }
        }
    }
}
