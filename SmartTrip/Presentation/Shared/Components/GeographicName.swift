import SwiftUI

struct GeographicName: View {
    let query: PlaceEnrichmentQuery
    @Environment(\.locale) private var locale
    @Environment(\.placeEnrichmentRepository) private var repository
    @State private var names = GeographicNamesModel()

    var body: some View {
        Text(names.name(query, language: locale.language.languageCode?.identifier ?? "en"))
            .task(id: "\(query.hashValue):\(locale.identifier)") {
                await names.load(
                    [query],
                    language: locale.language.languageCode?.identifier ?? "en",
                    repository: repository,
                )
            }
    }
}
