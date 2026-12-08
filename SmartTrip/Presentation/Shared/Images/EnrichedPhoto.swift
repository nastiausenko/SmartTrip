import SwiftUI
import Observation

extension EnvironmentValues {
    @Entry var placeEnrichmentRepository: (any PlaceEnrichmentRepository)? = nil
    @Entry var placeImageLoader: ImageLoader? = nil
}

@MainActor @Observable
final class CardPhotoModel {
    private(set) var photo: PlacePhoto?
    private var query: PlaceEnrichmentQuery?

    func currentPhoto(for request: PlaceEnrichmentQuery) -> PlacePhoto? {
        query == request ? photo : nil
    }

    func load(_ request: PlaceEnrichmentQuery, repository: any PlaceEnrichmentRepository) async {
        if query != request {
            photo = repository.cachedPhotos(for: request).flatMap { $0.primary ?? $0.additional.first }
            query = request
        }
        do {
            guard case let .resolved(identity) = try await repository.resolve(request) else {
                try Task.checkCancellation()
                if query == request { photo = nil }
                EnrichmentDiagnostics.event("card", "fallback", detail: "reason=unresolved")
                return
            }
            let result = try await repository.primaryPhoto(for: identity, language: request.language)
            try Task.checkCancellation()
            guard query == request else { return }
            photo = result.status == .available ? result.primary ?? result.additional.first : nil
            EnrichmentDiagnostics.event("card", "metadata", detail: "photo_present=\(photo != nil)")
        } catch {
            EnrichmentDiagnostics.event("card", "fallback", detail: EnrichmentDiagnostics.failure(error))
        }
    }
}

private struct EnrichedPhoto: ViewModifier {
    let query: PlaceEnrichmentQuery?
    @Environment(\.placeEnrichmentRepository) private var repository
    @Environment(\.placeImageLoader) private var loader
    @Environment(\.locale) private var locale
    @State private var visible = false
    @State private var model = CardPhotoModel()

    private var request: PlaceEnrichmentQuery? {
        guard var query else { return nil }
        query.language = locale.language.languageCode?.identifier ?? "en"
        return query
    }

    func body(content: Content) -> some View {
        content.overlay {
            if let request, let photo = model.currentPhoto(for: request) ?? repository?.cachedPhotos(for: request).flatMap({ $0.primary ?? $0.additional.first }), let loader {
                GeometryReader { geometry in
                    PlacePhotoImage(photo: photo, loader: loader, size: geometry.size, loadEnabled: visible, placeholder: { content }, fallback: { content })
                        .contextMenu {
                            Text(photo.author)
                            Link("Wikimedia Commons", destination: photo.sourceURL)
                            Link(photo.license, destination: photo.licenseURL)
                            Text(photo.attribution)
                            Text("Resized or cropped thumbnail")
                        }
                        .accessibilityLabel("Photo. Touch and hold for author, source and license.")
                }
                .allowsHitTesting(true)
            }
        }
        .onScrollVisibilityChange(threshold: 0.01) {
            visible = $0
            EnrichmentDiagnostics.event("card", "visibility", detail: "visible=\($0) repository=\(repository != nil) loader=\(loader != nil) query=\(query != nil)")
        }
        .task(id: "\(visible):\(request?.hashValue ?? 0)") {
            guard visible, let request, let repository, loader != nil else {
                EnrichmentDiagnostics.event("card", "skip", detail: "visible=\(visible) repository=\(repository != nil) loader=\(loader != nil) query=\(query != nil)")
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(200))
                try Task.checkCancellation()
                EnrichmentDiagnostics.event("card", "enrichment_start")
                await model.load(request, repository: repository)
            } catch {
                EnrichmentDiagnostics.event("card", "cancelled_before_resolve")
            }
        }
    }
}

extension View {
    func commonsPhoto(_ query: PlaceEnrichmentQuery?) -> some View { modifier(EnrichedPhoto(query: query)) }
}


// Each surface uses the same local reference and matching hints.
extension PlaceEnrichmentQuery {
    static func destination(_ destination: DestinationPlan) -> Self? {
        guard destination.coverAssetName == nil, let coordinate = destination.coordinate else { return nil }
        return Self(name: destination.name, kind: .city, coordinate: coordinate, reference: .destination(destination.id))
    }

    static func savedPlace(_ place: SavedPlace) -> Self {
        Self(name: place.name, kind: .place, coordinate: place.coordinate,
             reference: place.providerPlaceID.map { .mapKitPlace($0) } ?? .savedPlace(place.id))
    }
}
