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
        onSaveDestination: @escaping (DestinationPlan) throws -> Void,
    ) {
        self.searchService = searchService
        self.onSaveDestination = onSaveDestination
        isEditing = destination != nil
        _editor = State(initialValue: DestinationEditorViewModel(
            destination: destination,
            searchService: searchService,
            trip: trip,
        ))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                SheetCloseHeader()

                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(isEditing ? L10n.text("Edit Destination") : L10n.text("Add Destination"))
                                .font(.system(size: 26, weight: .bold))

                            Text(L10n.text("Fill in the details for this stop"))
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

                            Text(
                                L10n
                                    .text(
                                        "You can always add transportation, accommodation, places to visit and more details after creating your trip.",
                                    ),
                            )
                            .font(.system(size: 15))
                            .foregroundStyle(TripStyle.secondary)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 20)).tripShadow()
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
                            editor.saveErrorMessage = L10n.error(error)
                        }
                    }
                } label: {
                    Text(isEditing ? L10n.text("Save Destination") : L10n.text("Add Destination"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(TripStyle.blue, in: Capsule()).tripShadow()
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
            if destinationFocused {
                await editor.search()
            }
        }
        .onChange(of: destinationFocused) {
            if !destinationFocused {
                editor.dismissSuggestions()
            }
        }
        .onDisappear { editor.cancel() }
        .alert(L10n.text("Couldn't get location"), isPresented: Binding(
            get: { editor.resolutionErrorMessage != nil },
            set: {
                if !$0 {
                    editor.resolutionErrorMessage = nil
                }
            },
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(editor.resolutionErrorMessage ?? "")
        }
        .alert(L10n.text("Couldn't save destination"), isPresented: Binding(
            get: { editor.saveErrorMessage != nil },
            set: {
                if !$0 {
                    editor.saveErrorMessage = nil
                }
            },
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(editor.saveErrorMessage ?? "")
        }
    }

    private var destinationField: some View {
        VStack(alignment: .leading, spacing: 10) {
            fieldLabel(L10n.text("Destination"))

            SearchBar(
                placeholder: L10n.text("Search city or town"),
                text: Binding(get: { editor.searchText }, set: editor.updateQuery),
                focus: $destinationFocused,
                isLoading: editor.isSearching || editor.isResolving,
                background: TripStyle.panel,
            )
            .accessibilityLabel(L10n.text("Destination"))
            .onSubmit { searchRetry += 1 }
            .modifier(SearchDropdown(isPresented: showsSearchPopup) { searchPopup })
        }
    }

    private var showsSearchPopup: Bool {
        destinationFocused && !editor.isSearching && !editor.isResolving
            && (!editor.results.isEmpty || editor.hasSearched || editor.searchErrorMessage != nil)
    }

    private var searchPopup: some View {
        LocationSearchSuggestions(
            results: editor.results,
            error: editor.searchErrorMessage,
            emptyMessage: L10n.text("No places found."),
            retry: { searchRetry += 1 },
            select: { item in
                destinationFocused = false
                Task { await editor.select(item) }
            }
        )
    }

    private var stayDates: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                fieldLabel(L10n.text("Stay dates"), optional: true)

                Spacer()

                if editor.draft.arrivalDate != nil || editor.draft.departureDate != nil {
                    Button(L10n.text("Clear")) {
                        editor.draft.arrivalDate = nil
                        editor.draft.departureDate = nil
                    }
                    .font(.system(size: 14))
                }
            }

            HStack(alignment: .top, spacing: 16) {
                OptionalDateField(
                    L10n.text("Arrival date"),
                    date: $editor.draft.arrivalDate,
                    earliestDate: max(
                        Calendar.current.startOfDay(for: Date()),
                        editor.arrivalLimits.earliest ?? .distantPast,
                    ),
                    latestDate: editor.arrivalLimits.latest ?? .distantFuture,
                )

                OptionalDateField(
                    L10n.text("Departure date"),
                    date: $editor.draft.departureDate,
                    earliestDate: max(
                        Calendar.current.startOfDay(for: Date()),
                        editor.departureLimits.earliest ?? .distantPast,
                    ),
                    latestDate: editor.departureLimits.latest ?? .distantFuture,
                )
            }
            if let message = editor.dateConflictMessage {
                Label(message, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var notesPlaceholder: some View {
        VStack(alignment: .leading, spacing: 10) {
            fieldLabel(L10n.text("Notes"), optional: true)

            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "note.text")
                        .font(.system(size: 22))
                        .foregroundStyle(TripStyle.blue)

                    Text(L10n.text("e.g. Places to see, reservations..."))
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
            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16)).tripShadow()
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


}

#if DEBUG
    #Preview {
        AddDestinationView(searchService: PreviewLocationSearchService(), onSaveDestination: { _ in })
    }
#endif
