import SwiftUI

extension EnvironmentValues {
    @Entry var accommodationRepository: any AccommodationRepository?

    @Entry var accommodationSearchService: any AccommodationSearchService? = nil
}

struct AccommodationEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: AccommodationViewModel
    let repository: any AccommodationRepository
    let searchService: any AccommodationSearchService
    let destinationCoordinate: GeographicCoordinate?
    let onSave: () -> Void
    var destination: DestinationPlan? = nil
    var fallbackImage: UIImage? = nil
    @Environment(\.placeEnrichmentRepository) private var enrichment
    @State private var retry = 0
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(model.accommodation == nil ? L10n.text("Add Accommodation") : L10n.text("Edit Accommodation"))
                        .font(.title2.bold())
                    Text(
                        L10n
                            .text(
                                "Search for accommodation within 30 km of this destination, then confirm its details.",
                            ),
                    )
                    .font(.system(size: 15)).foregroundStyle(TripStyle.secondary)
                    SearchBar(
                        placeholder: L10n.text("Search accommodation"),
                        text: $model.query,
                        focus: $searchFocused,
                        isLoading: model.isSearching,
                        background: .white,
                    )
                    .onSubmit { retry += 1 }
                    .modifier(SearchDropdown(isPresented: searchFocused && !model.isSearching && (model.hasSearched || model.searchError != nil || !model.results.isEmpty)) {
                        searchSuggestions
                    })
                    .zIndex(10)
                    VStack(alignment: .leading, spacing: 14) {
                        Text(L10n.text("Accommodation")).font(.headline)
                        field(L10n.text("Name"), text: $model.name, icon: "bed.double")
                        Divider().overlay(TripStyle.panel)
                        field(L10n.text("Address"), text: $model.address, icon: "mappin.and.ellipse")
                    }
                    .padding(16)
                    .background(.white, in: RoundedRectangle(cornerRadius: 20))
                    .tripShadow()
                    if let error = model.errorMessage {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                }
                .padding(24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(alignment: .top) {
                CornerPhotoBackground(photo: destinationPhoto, fallbackImage: fallbackImage)
            }
            .toolbar {
                Button(L10n.text("Cancel")) { dismiss() }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    if model.save(using: repository) {
                        onSave()
                        dismiss()
                    }
                } label: {
                    Text(L10n.text("Save Accommodation"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(TripStyle.blue, in: Capsule()).tripShadow()
                }
                .buttonStyle(.plain)
                .disabled(!model.canSave)
                .opacity(model.canSave ? 1 : 0.55)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(TripStyle.background)
            }
        }
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task(id: "\(retry):\(model.query)") {
            await model.search(using: searchService, near: destinationCoordinate)
        }
        .onDisappear { model.cancelSearch() }
    }

    private var searchSuggestions: some View {
        LocationSearchSuggestions(
            results: model.results,
            error: model.searchError,
            emptyMessage: L10n.text("No accommodation found. Try another name."),
            retry: { retry += 1 },
            select: { candidate in
                model.select(candidate)
                searchFocused = false
            }
        )
    }

    private var destinationPhoto: PlacePhoto? {
        guard let destination,
              let photos = enrichment?.cachedPhotos(for: .destinationName(destination)) else { return nil }
        return photos.primary ?? photos.additional.first
    }

    private func field(_ title: String, text: Binding<String>, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(TripStyle.secondary)
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(TripStyle.blue)
                TextField(title, text: text, axis: .vertical)
                    .font(.system(size: 15))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
            }
            .padding(.vertical, 4)
        }
    }
}
