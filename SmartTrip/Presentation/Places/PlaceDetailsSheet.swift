import SwiftUI

struct PlaceDetailsSelection: Identifiable {
    let id = UUID()
    let query: PlaceEnrichmentQuery
    let address: String?
    let category: PlaceCategory
    var save: (() -> Void)?
    var displayName: String? = nil
}

struct PlaceDetailsSheet: View {
    let selection: PlaceDetailsSelection
    @Environment(\.placeEnrichmentRepository) private var repository
    @Environment(\.placeImageLoader) private var loader
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var details: PlaceDetailsEnrichment?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(selection.displayName ?? selection.query.name).font(.title2.bold())
                    if let address = selection.address { Text(address).foregroundStyle(.secondary) }
                    Label(selection.category.title, systemImage: selection.category.systemImage)
                    if let coordinate = selection.query.coordinate, let url = URL(string: "https://maps.apple.com/?daddr=\(coordinate.latitude),\(coordinate.longitude)") {
                        Link("Directions", destination: url)
                    }
                    if let save = selection.save { Button("Save place", action: save).buttonStyle(.borderedProminent) }
                    if let photo = details?.photos.primary, let loader {
                        GeometryReader { geometry in
                            PlacePhotoImage(photo: photo, loader: loader, size: geometry.size,
                                            placeholder: { Color.gray.opacity(0.1) }, fallback: { Color.gray.opacity(0.1) })
                        }.frame(height: 210).clipShape(RoundedRectangle(cornerRadius: 16))
                        Text(photo.attribution).font(.caption).foregroundStyle(.secondary)
                        HStack { Link("Wikimedia Commons", destination: photo.sourceURL); Link(photo.license, destination: photo.licenseURL) }.font(.caption)
                    }
                    if let text = details?.description { Text(text) }
                    if let url = details?.wikipediaURL {
                        Link("Wikipedia (\(details?.language ?? "")) · CC BY-SA 4.0", destination: url).font(.caption)
                    }
                }.padding(20)
            }
            .background(TripStyle.background)
            .toolbar { Button("Done") { dismiss() } }
        }
        .task(id: selection.id) {
            guard let repository else { return }
            var query = selection.query
            query.language = locale.language.languageCode?.identifier ?? "en"
            let result = try? await repository.details(for: query)
            guard !Task.isCancelled else { return }
            details = result
            if let identity = result?.identity, let photos = try? await repository.primaryPhoto(for: identity, language: query.language), !Task.isCancelled {
                details = PlaceDetailsEnrichment(photos: photos, description: result?.description, wikipediaURL: result?.wikipediaURL, language: result?.language, identity: identity)
            }
        }
    }
}
