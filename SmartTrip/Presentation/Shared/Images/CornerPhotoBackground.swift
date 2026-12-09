import SwiftUI

struct CornerPhotoBackground: View {
    let photo: PlacePhoto?
    let fallbackImage: UIImage?
    @Environment(\.placeImageLoader) private var imageLoader
    private let coverPhotoHeight: CGFloat = 220

    var body: some View {
        ZStack(alignment: .top) {
            TripStyle.background.ignoresSafeArea()

            if (photo != nil && imageLoader != nil) || fallbackImage != nil {
                GeometryReader { geometry in
                    Group {
                        if let photo, let imageLoader {
                            PlacePhotoImage(
                                photo: photo,
                                loader: imageLoader,
                                size: CGSize(width: geometry.size.width, height: coverPhotoHeight),
                                placeholder: { fallbackCover },
                                fallback: { fallbackCover },
                            )
                        } else {
                            fallbackCover
                        }
                    }
                    .frame(width: geometry.size.width, height: coverPhotoHeight)
                    .clipped()
                    .saturation(0.7)
                    .opacity(0.85)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: 0.2),
                                .init(color: .clear, location: 0.85),
                            ],
                            startPoint: .topTrailing,
                            endPoint: .bottomLeading,
                        )
                    }
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: 0.3),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .top,
                            endPoint: .bottom,
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(height: coverPhotoHeight)
            }
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var fallbackCover: some View {
        if let image = fallbackImage {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            Color.clear
        }
    }

}
