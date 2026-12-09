import SwiftUI

private struct AccommodationRepositoryKey: EnvironmentKey {
    static let defaultValue: (any AccommodationRepository)? = nil
}

private struct AccommodationSearchServiceKey: EnvironmentKey {
    static let defaultValue: (any AccommodationSearchService)? = nil
}

extension EnvironmentValues {
    var accommodationRepository: (any AccommodationRepository)? {
        get { self[AccommodationRepositoryKey.self] }
        set { self[AccommodationRepositoryKey.self] = newValue }
    }
    var accommodationSearchService: (any AccommodationSearchService)? {
        get { self[AccommodationSearchServiceKey.self] }
        set { self[AccommodationSearchServiceKey.self] = newValue }
    }
}

struct AccommodationEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: AccommodationViewModel
    let repository: any AccommodationRepository
    let searchService: any AccommodationSearchService
    let destinationCoordinate: GeographicCoordinate?
    let onSave: () -> Void
    @State private var retry = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(model.accommodation == nil ? L10n.text("Add Accommodation") : L10n.text("Edit Accommodation"))
                        .font(.system(size: 26, weight: .bold))
                    Text(L10n.text("Search for accommodation within 30 km of this destination, then confirm its details."))
                        .font(.system(size: 15)).foregroundStyle(TripStyle.secondary)
                    SearchBar(placeholder: L10n.text("Search accommodation"), text: $model.query, background: TripStyle.panel)
                        .onSubmit { retry += 1 }
                    if model.isSearching {
                        ProgressView(L10n.text("Searching…"))
                    } else if let error = model.searchError {
                        Text(error).font(.callout).foregroundStyle(TripStyle.secondary)
                        Button(L10n.text("Retry")) { retry += 1 }
                    } else if model.hasSearched && model.results.isEmpty {
                        Text(L10n.text("No accommodation found. Try another name."))
                            .font(.callout).foregroundStyle(TripStyle.secondary)
                    }
                    ForEach(model.results) { candidate in
                        Button { model.select(candidate) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "bed.double").foregroundStyle(TripStyle.blue)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(candidate.name).font(.system(size: 15, weight: .semibold))
                                    if let address = candidate.address {
                                        Text(address).font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                                    }
                                }
                                Spacer()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16))
                        }.buttonStyle(.plain)
                    }
                    field(L10n.text("Name"), text: $model.name, icon: "bed.double")
                    field(L10n.text("Address"), text: $model.address, icon: "mappin.and.ellipse")
                    if let error = model.errorMessage {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                }
                .padding(24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(TripStyle.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("Cancel")) { dismiss() }
                }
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
                        .background(TripStyle.blue, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!model.canSave)
                .opacity(model.canSave ? 1 : 0.55)
                .padding(.horizontal, 24).padding(.vertical, 12)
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

    private func field(_ title: String, text: Binding<String>, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 16, weight: .semibold))
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(TripStyle.blue)
                TextField(title, text: text, axis: .vertical)
                    .font(.system(size: 15))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
            }
            .padding(16)
            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}
