//
//  AddDestinationView.swift
//  SmartTrip
//
//  Created by Анастасія on 21.09.2026.
//
import SwiftUI

struct AddDestinationView: View {
    let searchService: any LocationSearchService
    @Environment(\.dismiss) private var dismiss

    let onSaveDestination: (DestinationPlan) throws -> Void
    private let isEditing: Bool
    @State private var editor: DestinationEditorViewModel
    @State private var searchRetry = 0
    @FocusState private var destinationFocused: Bool

    init(
        searchService: any LocationSearchService,
        destination: DestinationPlan? = nil,
        trip: TripPlan? = nil,
        onSaveDestination: @escaping (DestinationPlan) throws -> Void
    ) {
        self.searchService = searchService
        self.onSaveDestination = onSaveDestination
        isEditing = destination != nil
        _editor = State(initialValue: DestinationEditorViewModel(destination: destination, searchService: searchService, trip: trip))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(TripStyle.secondary)
                        .frame(width: 44, height: 44, alignment: .leading)
                }
                .accessibilityLabel("Close")
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(isEditing ? "Edit Destination" : "Add Destination")
                                .font(.system(size: 26, weight: .bold))

                            Text("Fill in the details for this stop")
                                .font(.system(size: 16))
                                .foregroundStyle(TripStyle.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        destinationField
                            .zIndex(10)

                        stayDates

                        notesPlaceholder

                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: "lightbulb.max")
                                .font(.system(size: 31, weight: .light))
                                .foregroundStyle(TripStyle.blue)
                                .frame(width: 34)
                                .padding(.top, 3)

                            Text("You can always add transportation, accommodation, places to visit and more details after creating your trip.")
                                .font(.system(size: 15))
                                .foregroundStyle(TripStyle.secondary)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 20))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 4)
                    .padding(.bottom, 20)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .background(TripStyle.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    if let destination = editor.destinationToSave() {
                        do {
                            try onSaveDestination(destination)
                            dismiss()
                        } catch {
                            editor.saveErrorMessage = error.localizedDescription
                        }
                    }
                } label: {
                    Text(isEditing ? "Save Destination" : "Add Destination")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(TripStyle.blue, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!editor.canSave)
                .opacity(editor.canSave ? 1 : 0.55)
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .background(TripStyle.background)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(TripStyle.background)
        .task(id: "\(destinationFocused):\(searchRetry):\(editor.searchText)") {
            if destinationFocused { await editor.search() }
        }
        .onChange(of: destinationFocused) {
            if !destinationFocused { editor.dismissSuggestions() }
        }
        .onDisappear { editor.cancel() }
        .alert("Couldn't get location", isPresented: Binding(
            get: { editor.resolutionErrorMessage != nil },
            set: { if !$0 { editor.resolutionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(editor.resolutionErrorMessage ?? "")
        }
        .alert("Couldn't save destination", isPresented: Binding(
            get: { editor.saveErrorMessage != nil },
            set: { if !$0 { editor.saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(editor.saveErrorMessage ?? "")
        }
    }

    private var destinationField: some View {
        VStack(alignment: .leading, spacing: 10) {
            fieldLabel("Destination")

            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 23))
                    .foregroundStyle(TripStyle.blue)

                TextField(
                    "",
                    text: Binding(get: { editor.searchText }, set: editor.updateQuery),
                    prompt: Text("Search city or town").foregroundStyle(TripStyle.secondary)
                )
                .font(.system(size: 15))
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .accessibilityLabel("Destination")
                .focused($destinationFocused)
                .submitLabel(.search)
                .onSubmit { searchRetry += 1 }

                ZStack {
                    if editor.isSearching || editor.isResolving {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Loading locations")
                    } else {
                        Image(systemName: "map")
                            .font(.system(size: 23))
                            .foregroundStyle(TripStyle.blue)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 40, height: 42)
                .background(TripStyle.blue.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .frame(minHeight: 54)
            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(alignment: .topLeading) {
                GeometryReader { field in
                    if showsSearchPopup {
                        searchPopup
                            .frame(width: field.size.width, alignment: .leading)
                            .offset(y: field.size.height + 4)
                    }
                }
            }
        }
    }

    private var showsSearchPopup: Bool {
        destinationFocused && !editor.isSearching && !editor.isResolving
            && (!editor.results.isEmpty || editor.hasSearched || editor.searchErrorMessage != nil)
    }

    private var searchPopup: some View {
        VStack(spacing: 0) {
            if let message = editor.searchErrorMessage {
                HStack(alignment: .top, spacing: 12) {
                    Text(message)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Retry") { searchRetry += 1 }
                }
                .font(.system(size: 14))
                .padding(14)
            } else if editor.results.isEmpty {
                Text("No places found.")
                    .font(.system(size: 14))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            } else {
                searchSuggestions
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(TripStyle.secondary.opacity(0.2), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
    }

    private var stayDates: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                fieldLabel("Stay dates", optional: true)

                Spacer()

                if editor.draft.arrivalDate != nil || editor.draft.departureDate != nil {
                    Button("Clear") {
                        editor.draft.arrivalDate = nil
                        editor.draft.departureDate = nil
                    }
                    .font(.system(size: 14))
                }
            }

            HStack(alignment: .top, spacing: 16) {
                OptionalDateField("Arrival date", date: $editor.draft.arrivalDate, earliestDate: editor.arrivalLimits.earliest ?? .distantPast, latestDate: editor.arrivalLimits.latest ?? .distantFuture)

                OptionalDateField(
                    "Departure date",
                    date: $editor.draft.departureDate,
                    earliestDate: editor.departureLimits.earliest ?? .distantPast,
                    latestDate: editor.departureLimits.latest ?? .distantFuture
                )
            }
            if let message = editor.dateConflictMessage {
                Label(message, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var notesPlaceholder: some View {
        VStack(alignment: .leading, spacing: 10) {
            fieldLabel("Notes", optional: true)

            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "note.text")
                        .font(.system(size: 22))
                        .foregroundStyle(TripStyle.blue)

                    Text("e.g. Places to see, reservations...")
                        .font(.system(size: 15))
                        .foregroundStyle(TripStyle.secondary)
                }

                Text("0/200")
                    .font(.system(size: 13))
                    .foregroundStyle(TripStyle.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func fieldLabel(_ title: String, optional: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .fontWeight(.semibold)
            if optional {
                Text("(optional)")
                    .foregroundStyle(TripStyle.secondary)
            }
        }
        .font(.system(size: 16))
    }

    private var searchSuggestions: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(editor.results) { item in
                    Button {
                        destinationFocused = false
                        Task { await editor.select(item) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(TripStyle.ink)
                                .lineLimit(1)

                            if let address = item.address ?? item.country {
                                Text(address)
                                    .font(.system(size: 13))
                                    .foregroundStyle(TripStyle.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(minHeight: 64)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider()
                }
            }
        }
        .frame(height: min(CGFloat(editor.results.count) * 76, 240))
        .scrollDismissesKeyboard(.never)
    }

}

#if DEBUG
#Preview {
    AddDestinationView(searchService: PreviewLocationSearchService(), onSaveDestination: { _ in })
}
#endif
