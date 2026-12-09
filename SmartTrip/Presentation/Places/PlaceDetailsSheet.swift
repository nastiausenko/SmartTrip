import MapKit
import SwiftUI

struct PlaceDetailsSelection: Identifiable {
    let id = UUID()
    let query: PlaceEnrichmentQuery
    let address: String?
    let category: PlaceCategory
    var save: (() -> Void)?
    var displayName: String?
}

struct PlaceDetailsSheet: View {
    let selection: PlaceDetailsSelection

    @Environment(\.placeEnrichmentRepository) private var repository
    @Environment(\.placeImageLoader) private var loader
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    @State private var details: PlaceDetailsEnrichment?
    @State private var cachedName: String?
    @State private var cachedPhotos: PlacePhotoEnrichment?

    @State private var isLoading = true
    @State private var isSaved = false
    @State private var showMap = false

    private let photoHeight: CGFloat = 280

    private var title: String {
        details?.localizedName
            ?? cachedName
            ?? selection.displayName
            ?? selection.query.name
    }

    private var photo: PlacePhoto? {
        details?.photos.primary ?? cachedPhotos?.primary
    }

    private var coordinate: CLLocationCoordinate2D? {
        guard let coordinate = selection.query.coordinate,
              coordinate.isValid
        else {
            return nil
        }

        return CLLocationCoordinate2D(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                photoHeader

                VStack(alignment: .leading, spacing: 18) {
                    placeInformation
                    actionButtons

                    if let photo {
                        photoCredits(photo)
                    }

                    aboutSection
                }
                .padding(20)
                .padding(.bottom, 16)
                .background {
                    UnevenRoundedRectangle(
                        topLeadingRadius: 28,
                        topTrailingRadius: 28,
                    )
                    .fill(TripStyle.background)
                }
                .padding(.top, -24)
            }
        }
        .scrollIndicators(.hidden)
        .background(TripStyle.background)
        .tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showMap) {
            if let coordinate {
                PlaceAreaMapSheet(
                    title: title,
                    coordinate: coordinate,
                    systemImage: selection.category.systemImage,
                )
            }
        }
        .task(id: "\(selection.id):\(locale.identifier)") {
            await loadDetails()
        }
    }
}

// MARK: - Photo Header

private extension PlaceDetailsSheet {
    var photoHeader: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topTrailing) {
                photoContent(size: geometry.size)

                LinearGradient(
                    colors: [
                        .black.opacity(0.16),
                        .clear,
                    ],
                    startPoint: .top,
                    endPoint: .center,
                )
                .allowsHitTesting(false)

                closeButton
                    .padding(16)
            }
        }
        .frame(height: photoHeight)
        .clipped()
    }

    @ViewBuilder
    func photoContent(size: CGSize) -> some View {
        if let photo, let loader {
            PlacePhotoImage(
                photo: photo,
                loader: loader,
                size: size,
                placeholder: {
                    photoLoadingPlaceholder
                },
                fallback: {
                    photoPlaceholder
                },
            )
        } else if isLoading {
            photoLoadingPlaceholder
        } else {
            photoPlaceholder
        }
    }

    var photoPlaceholder: some View {
        ZStack {
            TripStyle.panel

            Image(systemName: "camera")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(TripStyle.secondary.opacity(0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var photoLoadingPlaceholder: some View {
        ZStack {
            TripStyle.panel

            ProgressView()
                .controlSize(.large)
                .tint(TripStyle.blue)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Text(L10n.text("Done"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TripStyle.blue)
                .padding(.horizontal, 20)
                .frame(height: 44)
                .background(.regularMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Place Information

private extension PlaceDetailsSheet {
    var placeInformation: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(TripStyle.ink)
                .fixedSize(horizontal: false, vertical: true)

            if let address = selection.address,
               !address.isEmpty
            {
                addressRow(address)
            }

            categoryRow
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func addressRow(_ address: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(TripStyle.secondary)
                .frame(width: 24)

            Text(address)
                .font(.system(size: 15))
                .foregroundStyle(TripStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var categoryRow: some View {
        HStack(spacing: 10) {
            Image(systemName: selection.category.systemImage)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 24)

            Text(selection.category.title)
                .font(.system(size: 15, weight: .semibold))
        }
        .foregroundStyle(TripStyle.ink)
    }
}

// MARK: - Actions

private extension PlaceDetailsSheet {
    var actionButtons: some View {
        HStack(spacing: 8) {
            if let save = selection.save {
                Button {
                    guard !isSaved else {
                        return
                    }

                    save()

                    withAnimation(.easeInOut(duration: 0.2)) {
                        isSaved = true
                    }
                } label: {
                    actionLabel(
                        isSaved ? L10n.text("Saved") : L10n.text("Save place"),
                        systemImage: isSaved
                            ? "checkmark"
                            : "bookmark",
                        prominent: !isSaved,
                    )
                }
                .buttonStyle(.plain)
                .disabled(isSaved)
            }

            if coordinate != nil {
                Button {
                    openDirections()
                } label: {
                    actionLabel(
                        L10n.text("Directions"),
                        systemImage: "location",
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showMap = true
                } label: {
                    actionLabel(
                        L10n.text("View area"),
                        systemImage: "map",
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    func actionLabel(
        _ title: String,
        systemImage: String,
        prominent: Bool = false,
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))

            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(prominent ? Color.white : TripStyle.blue)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .padding(.horizontal, 6)
        .background(
            prominent ? TripStyle.blue : Color.white,
            in: Capsule(),
        )
        .shadow(
            color: TripStyle.blue.opacity(prominent ? 0.18 : 0.06),
            radius: 7,
            x: 0,
            y: 3,
        )
    }

    func openDirections() {
        guard let coordinate else {
            return
        }

        let placemark = MKPlacemark(coordinate: coordinate)
        let mapItem = MKMapItem(placemark: placemark)

        mapItem.name = title

        mapItem.openInMaps(
            launchOptions: [
                MKLaunchOptionsDirectionsModeKey:
                    MKLaunchOptionsDirectionsModeWalking
            ],
        )
    }
}

// MARK: - About

private extension PlaceDetailsSheet {
    @ViewBuilder
    var aboutSection: some View {
        if let description = details?.description,
           !description.isEmpty
        {
            aboutCard {
                Text(description)
                    .font(.system(size: 15))
                    .foregroundStyle(TripStyle.ink.opacity(0.8))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                if let url = details?.wikipediaURL {
                    wikipediaLink(url)
                }
            }
        } else if isLoading {
            aboutCard {
                aboutLoadingPlaceholder
            }
        } else if let url = details?.wikipediaURL {
            aboutCard {
                wikipediaLink(url)
            }
        }
    }

    func aboutCard(
        @ViewBuilder content: () -> some View,
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("About"))
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(TripStyle.ink)

            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(
            .white.opacity(0.9),
            in: RoundedRectangle(cornerRadius: 22),
        )
    }

    var aboutLoadingPlaceholder: some View {
        VStack(alignment: .leading, spacing: 9) {
            RoundedRectangle(cornerRadius: 4)
                .fill(TripStyle.panel)
                .frame(height: 10)

            RoundedRectangle(cornerRadius: 4)
                .fill(TripStyle.panel)
                .frame(height: 10)

            RoundedRectangle(cornerRadius: 4)
                .fill(TripStyle.panel)
                .frame(width: 180, height: 10)
        }
        .padding(.vertical, 4)
        .accessibilityLabel(L10n.text("Loading description"))
    }

    func wikipediaLink(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Link(destination: url) {
                HStack(spacing: 6) {
                    Text(L10n.text("Read more on Wikipedia"))
                        .font(.system(size: 14, weight: .semibold))

                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(TripStyle.blue)
            }

            Link(
                L10n.text("Wikipedia · CC BY-SA 4.0"),
                destination: URL(
                    string: "https://creativecommons.org/licenses/by-sa/4.0/",
                )!,
            )
            .font(.system(size: 10))
            .foregroundStyle(TripStyle.secondary)
        }
    }
}

// MARK: - Photo Credits

private extension PlaceDetailsSheet {
    func photoCredits(_ photo: PlacePhoto) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "camera")
                .font(.system(size: 10))
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(L10n.text("Photo:"))

                    if let authorURL = photo.authorURL {
                        Link(photo.author, destination: authorURL)
                    } else {
                        Text(photo.author)
                    }
                }

                HStack(spacing: 4) {
                    Link(
                        L10n.text("Wikimedia Commons"),
                        destination: photo.sourceURL,
                    )

                    Text("·")

                    Link(
                        photo.license,
                        destination: photo.licenseURL,
                    )
                }
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(TripStyle.secondary)
        .tint(TripStyle.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Data Loading

@MainActor
private extension PlaceDetailsSheet {
    func loadDetails() async {
        isLoading = true
        details = nil
        cachedName = nil
        cachedPhotos = nil

        guard let repository else {
            isLoading = false
            return
        }

        var query = selection.query
        query.language = locale.language.languageCode?.identifier ?? "en"

        cachedName = repository.cachedName(
            for: query,
            language: query.language,
        )

        cachedPhotos = repository.cachedPhotos(for: query)

        do {
            let result = try await repository.details(for: query)

            try Task.checkCancellation()

            withAnimation(.easeInOut(duration: 0.2)) {
                details = result
                isLoading = false
            }
        } catch {
            guard !Task.isCancelled else {
                return
            }

            withAnimation(.easeInOut(duration: 0.2)) {
                isLoading = false
            }
        }
    }
}

// MARK: - Place Area Map

private struct PlaceAreaMapSheet: View {
    let title: String
    let coordinate: CLLocationCoordinate2D
    let systemImage: String

    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition

    init(
        title: String,
        coordinate: CLLocationCoordinate2D,
        systemImage: String,
    ) {
        self.title = title
        self.coordinate = coordinate
        self.systemImage = systemImage

        _camera = State(
            initialValue: .region(
                MKCoordinateRegion(
                    center: coordinate,
                    latitudinalMeters: 1200,
                    longitudinalMeters: 1200,
                ),
            ),
        )
    }

    var body: some View {
        NavigationStack {
            Map(position: $camera) {
                Marker(
                    title,
                    systemImage: systemImage,
                    coordinate: coordinate,
                )
                .tint(TripStyle.blue)
            }
            .mapStyle(
                .standard(
                    elevation: .flat,
                    emphasis: .muted,
                ),
            )
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.text("Done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(TripStyle.blue)
    }
}
