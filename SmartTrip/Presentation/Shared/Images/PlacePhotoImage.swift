import SwiftUI

/// Lazy adapter only. Callers retain the photo's attribution for their credit UI.
struct PlacePhotoImage<Placeholder: View, Fallback: View>: View {
    let photo: PlacePhoto?
    let loader: ImageLoader
    let size: CGSize
    @ViewBuilder let placeholder: () -> Placeholder
    @ViewBuilder let fallback: () -> Fallback
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    @State private var failed = false

    private struct Request: Hashable {
        let id: UUID?
        let url: URL?
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if failed || photo == nil {
                fallback()
            } else {
                placeholder()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: Request(id: photo?.id, url: photo?.thumbnailURL, width: size.width, height: size.height, scale: scale)) {
            image = nil
            failed = false
            guard let photo else { return }
            do {
                let loaded = try await loader.image(for: photo, size: size, scale: scale)
                try Task.checkCancellation()
                image = loaded
            } catch is CancellationError {
                // Disappearing views must not publish an error into their next request.
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }
}
