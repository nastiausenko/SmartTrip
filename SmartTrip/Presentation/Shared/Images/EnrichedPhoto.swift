import Observation
import SwiftUI

extension EnvironmentValues {
    @Entry var placeEnrichmentRepository: any PlaceEnrichmentRepository? = nil
    @Entry var placeImageLoader: ImageLoader? = nil
}

private struct EnrichedPhoto: ViewModifier {
    let query: PlaceEnrichmentQuery?
    @Environment(\.placeEnrichmentRepository) private var repository
    @Environment(\.placeImageLoader) private var loader
    @Environment(\.locale) private var locale
    @State private var visible = false

    private var request: PlaceEnrichmentQuery? {
        guard var query else {
            return nil
        }
        query.language = locale.language.languageCode?.identifier ?? "en"
        return query
    }

    func body(content: Content) -> some View {
        content.overlay {
            if let request,
               let photo = repository?.cachedPhotos(for: request).flatMap({ $0.primary ?? $0.additional.first }),
               let loader
            {
                GeometryReader { geometry in
                    PlacePhotoImage(
                        photo: photo,
                        loader: loader,
                        size: geometry.size,
                        loadEnabled: visible,
                        placeholder: { content },
                        fallback: { content },
                    )
                    .contextMenu {
                        Text(photo.author)
                        Link(L10n.text("Wikimedia Commons"), destination: photo.sourceURL)
                        Link(photo.license, destination: photo.licenseURL)
                        Text(photo.attribution)
                        Text(L10n.text("Resized or cropped thumbnail"))
                    }
                    .accessibilityLabel(L10n.text("Photo. Touch and hold for author, source and license."))
                }
                .allowsHitTesting(true)
            }
        }
        .onScrollVisibilityChange(threshold: 0.01) {
            visible = $0
            EnrichmentDiagnostics.event(
                "card",
                "visibility",
                detail: "visible=\($0) repository=\(repository != nil) loader=\(loader != nil) query=\(query != nil)",
            )
        }
    }
}

extension View {
    func commonsPhoto(_ query: PlaceEnrichmentQuery?) -> some View { modifier(EnrichedPhoto(query: query)) }
}

/// Each surface uses the same local reference and matching hints.
extension PlaceEnrichmentQuery {
    static func destination(_ destination: DestinationPlan) -> Self? {
        guard destination.coverAssetName == nil, let coordinate = destination.coordinate else {
            return nil
        }
        return Self(
            name: destination.name,
            kind: .city,
            coordinate: coordinate,
            reference: .destination(destination.id),
        )
    }

    static func savedPlace(_ place: SavedPlace) -> Self {
        Self(
            name: place.name,
            kind: .place,
            coordinate: place.coordinate,
            reference: place.providerPlaceID.map { .mapKitPlace($0) } ?? .savedPlace(place.id),
        )
    }
}
