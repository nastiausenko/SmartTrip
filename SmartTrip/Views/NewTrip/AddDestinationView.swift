//
//  AddDestinationView.swift
//  SmartTrip
//
//  Created by Анастасія on 21.09.2026.
//
import SwiftUI
import SwiftData
import MapKit

struct AddDestinationView: View {
    @Environment(\.dismiss) private var dismiss
    
    @State private var searchText = ""
    @State private var searchResult: [MKMapItem] = []
    @State private var searchTask: Task<Void, Never>?
    
    var body: some View {
        NavigationStack {
            VStack {
                HStack {
                    TextField("Search city or destination", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: searchText) {
                            search()
                        }

                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                }
                .padding()
                .overlay(alignment: .top) {
                    if !searchResult.isEmpty {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(searchResult, id: \.self) { item in
                                    Button {
                                        selectDestination(item)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.name ?? "Unknown")
                                                .font(.headline)

                                            if let address = item.address?.shortAddress {
                                                Text(address)
                                                    .font(.subheadline)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding()
                                    }
                                    .buttonStyle(.plain)

                                    Divider()
                                }
                            }
                        }
                        .frame(maxHeight: 250)
                        .background(.background)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(radius: 5)
                        .padding(.horizontal)
                        .offset(y: 65)
                    }
                }

                Spacer()
            }
            .navigationTitle("Add Destination")
        }
    }
    
    private func search() {
        searchTask?.cancel()

        let query = searchText.trimmingCharacters(in: .whitespaces)

        guard !query.isEmpty else {
            searchResult = []
            return
        }

        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))

            guard !Task.isCancelled else { return }

            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query

            let search = MKLocalSearch(request: request)

            do {
                let response = try await search.start()

                guard !Task.isCancelled else { return }

                await MainActor.run {
                    searchResult = response.mapItems
                }
            } catch {
                print("Search error:", error)
            }
        }
    }
    
    private func selectDestination(_ item: MKMapItem) {
        print(item.name ?? "unknown")
        
        dismiss()
    }
}

#Preview {
    AddDestinationView()
}
