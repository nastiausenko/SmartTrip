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

    var onAddDestination: (DestinationPlan) -> Void = { _ in }

    @State private var searchText = ""
    @State private var searchResult: [LocationCandidate] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var selectedDestination: LocationCandidate?
    @State private var arrivalDate: Date?
    @State private var departureDate: Date?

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
                            Text("Add Destination")
                                .font(.system(size: 26, weight: .bold))

                            Text("Fill in the details for this stop")
                                .font(.system(size: 16))
                                .foregroundStyle(TripStyle.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        destinationField
                            .zIndex(1)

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
                    addDestination()
                } label: {
                    Text("Add Destination")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(TripStyle.blue, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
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
        .onChange(of: arrivalDate) {
            if let arrivalDate, let departureDate,
               !TripSchedule().isValid(startDate: arrivalDate, endDate: departureDate) {
                self.departureDate = arrivalDate
            }
        }
        .onDisappear {
            searchTask?.cancel()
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
                    text: $searchText,
                    prompt: Text("Search city or country").foregroundStyle(TripStyle.secondary)
                )
                .font(.system(size: 15))
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .accessibilityLabel("Destination")
                .onChange(of: searchText) {
                    if searchText != selectedDestination?.name {
                        selectedDestination = nil
                        search()
                    }
                }

                Image(systemName: "map")
                    .font(.system(size: 23))
                    .foregroundStyle(TripStyle.blue)
                    .frame(width: 40, height: 42)
                    .background(TripStyle.blue.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .frame(minHeight: 54)
            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(alignment: .top) {
                if !searchResult.isEmpty {
                    searchSuggestions
                        .offset(y: 62)
                }
            }
        }
    }

    private var stayDates: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                fieldLabel("Stay dates", optional: true)

                Spacer()

                if arrivalDate != nil || departureDate != nil {
                    Button("Clear") {
                        arrivalDate = nil
                        departureDate = nil
                    }
                    .font(.system(size: 14))
                }
            }

            HStack(alignment: .top, spacing: 16) {
                dateField("Arrival date", date: $arrivalDate)

                dateField(
                    "Departure date",
                    date: $departureDate,
                    earliestDate: arrivalDate ?? .distantPast
                )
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

    private func dateField(
        _ title: String,
        date: Binding<Date?>,
        earliestDate: Date = .distantPast
    ) -> some View {
        let defaultDate = max(Calendar.current.startOfDay(for: Date()), earliestDate)
        let selection = Binding<Date>(
            get: { date.wrappedValue ?? defaultDate },
            set: { date.wrappedValue = $0 }
        )

        return VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 15))

            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 19))
                    .foregroundStyle(TripStyle.blue)

                DatePicker(title, selection: selection, in: earliestDate..., displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .font(.system(size: 13))
                    .simultaneousGesture(TapGesture().onEnded {
                        if date.wrappedValue == nil {
                            date.wrappedValue = defaultDate
                        }
                    })
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 14))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var searchSuggestions: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(searchResult) { item in
                    Button {
                        selectDestination(item)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(TripStyle.ink)

                            if let address = item.address {
                                Text(address)
                                    .font(.system(size: 13))
                                    .foregroundStyle(TripStyle.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                    }
                    .buttonStyle(.plain)

                    Divider()
                }
            }
        }
        .frame(height: min(CGFloat(searchResult.count) * 70, 220))
        .background(TripStyle.background)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
    }

    private func search() {
        searchTask?.cancel()
        searchResult = []

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }

            do {
                let results = try await searchService.search(query: query, addressesOnly: false)
                guard !Task.isCancelled else { return }
                searchResult = results
            } catch {
                if !Task.isCancelled {
                    print("Search error:", error)
                }
            }
        }
    }

    private func selectDestination(_ item: LocationCandidate) {
        searchTask?.cancel()
        selectedDestination = item
        searchText = item.name
        searchResult = []
    }

    private func addDestination() {
        let name = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        onAddDestination(DestinationPlan(
            name: name,
            country: selectedDestination?.country,
            arrivalDate: arrivalDate,
            departureDate: departureDate,
            coordinate: selectedDestination?.coordinate
        ))
        dismiss()
    }
}

#if DEBUG
#Preview {
    AddDestinationView(searchService: PreviewLocationSearchService())
}
#endif
