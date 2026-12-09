import SwiftUI

/// Lazy adapter only. Callers retain the photo's attribution for their credit UI.
struct PlacePhotoImage<Placeholder: View, Fallback: View>: View {
    let photo: PlacePhoto?
    let loader: ImageLoader
    let size: CGSize
    var loadEnabled = true
    @ViewBuilder let placeholder: () -> Placeholder
    @ViewBuilder let fallback: () -> Fallback
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    @State private var failed = false
    @State private var loadedRequest: Request?

    private var request: Request { Request(
        id: photo?.id,
        url: photo?.thumbnailURL,
        width: size.width,
        height: size.height,
        scale: scale,
    ) }
    private var currentImage: UIImage? {
        if isSamePhoto, let image {
            return image
        }
        return photo.flatMap { loader.cachedImage(for: $0, size: size, scale: scale) }
    }

    private var isSamePhoto: Bool {
        loadedRequest?.id == request.id && loadedRequest?.url == request.url
    }

    private struct Request: Hashable {
        let id: UUID?
        let url: URL?
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
    }

    var body: some View {
        Group {
            if let image = currentImage {
                Image(uiImage: image).resizable().scaledToFill()
            } else if failed || photo == nil {
                fallback()
            } else {
                placeholder()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: "\(request.hashValue):\(loadEnabled)") {
            guard loadEnabled else {
                return
            }
            EnrichmentDiagnostics.event("photo_image", "start", detail: "photo_present=\(photo != nil)")
            // Keep the displayed photo while adapting to layout or keyboard size changes.
            if !isSamePhoto {
                image = nil
            }
            loadedRequest = request
            failed = false
            guard let photo else {
                EnrichmentDiagnostics.event("photo_image", "fallback", detail: "reason=no_photo")
                return
            }
            do {
                let loaded = try await loader.image(for: photo, size: size, scale: scale)
                try Task.checkCancellation()
                image = loaded
                EnrichmentDiagnostics.event("photo_image", "completed")
            } catch is CancellationError {
                EnrichmentDiagnostics.event("photo_image", "cancelled")
                // Disappearing views must not publish an error into their next request.
            } catch {
                guard !Task.isCancelled else {
                    EnrichmentDiagnostics.event("photo_image", "cancelled")
                    return
                }
                failed = true
                EnrichmentDiagnostics.event("photo_image", "fallback", detail: EnrichmentDiagnostics.failure(error))
            }
        }
    }
}
