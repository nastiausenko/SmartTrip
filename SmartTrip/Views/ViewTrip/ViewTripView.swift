//
//  ViewTripView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.11.2026.
//
import SwiftUI
import SwiftData
import UIKit

struct ViewTripView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var showEditTrip = false
    @State private var showDeleteConfirmation = false
    @State private var tripNameToDelete = ""
    @State private var showDeleteError = false
    @State private var deleteErrorMessage = ""
    let trip: Trip

    var body: some View {
        VStack(spacing: 0) {
            if trip.modelContext != nil && !trip.isDeleted {
                header

                ScrollView {
                    VStack(spacing: 14) {
                        tripCover
                        tripSummary
                        destinationsSection

                        TripRouteMap(destinations: destinationDetails.map(\.searchQuery))

                        additionalDetails
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TripStyle.background.ignoresSafeArea())
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .preference(key: TripTabBarHiddenKey.self, value: true)
        .navigationDestination(isPresented: $showEditTrip) {
            EditView(trip: trip)
        }
        .alert("Are you sure?", isPresented: $showDeleteConfirmation) {
            Button("Delete", role: .destructive, action: removeTrip)
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Delete \"\(tripNameToDelete)\"? This action cannot be undone.")
        }
        .alert("Couldn't delete trip", isPresented: $showDeleteError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(deleteErrorMessage)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Image(systemName: "arrow.left")
                    .frame(width: 44, height: 44)
                    .foregroundStyle(TripStyle.ink)
            }
            .accessibilityLabel("Back")

            Spacer()

            TripOptionsMenu(
                tripName: trip.name,
                startDate: trip.startDate,
                endDate: trip.endDate,
                onEdit: { showEditTrip = true },
                onDelete: {
                    tripNameToDelete = trip.name
                    showDeleteConfirmation = true
                }
            )
        }
        .font(.system(size: 21))
        .foregroundStyle(TripStyle.secondary)
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func removeTrip() {
        context.delete(trip)
        do {
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            deleteErrorMessage = error.localizedDescription
            showDeleteError = true
        }
    }

    private var tripCover: some View {
        let assetName = trip.coverAssetName ?? "Image"
        let photo = trip.coverPhotoData.flatMap { UIImage(data: $0) }

        return ZStack(alignment: .bottomLeading) {
            GeometryReader { geometry in
                Group {
                    if let photo {
                        Image(uiImage: photo).resizable()
                    } else {
                        Image(assetName).resizable()
                    }
                }
                .scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .overlay {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.08), .black.opacity(0.75)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                Text(trip.name)
                    .font(.system(size: 27, weight: .bold))

                Label("\(tripDateText) · \(tripDays) days", systemImage: "calendar")
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .padding(18)
        }
        .frame(height: 210)
        .overlay(alignment: .topLeading) {
            Label(status, systemImage: statusIcon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(TripStyle.blue)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.white.opacity(0.96), in: Capsule())
                .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private var tripSummary: some View {
        HStack(spacing: 0) {
            summaryItem("person.2", value: trip.travelersCount.formatted(), title: "Travelers")
            summaryDivider
            summaryItem("mappin.and.ellipse", value: trip.destinations.count.formatted(), title: "Destinations")
            summaryDivider
            summaryItem("bed.double", value: tripNights.formatted(), title: "Nights")
            summaryDivider
            summaryItem("wallet.bifold", value: budgetText ?? "—", title: "Budget")
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 6)
        .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 20))
    }

    private func summaryItem(_ icon: String, value: String, title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(TripStyle.blue)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(TripStyle.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var summaryDivider: some View {
        Rectangle()
            .fill(TripStyle.blue.opacity(0.15))
            .frame(width: 1, height: 56)
    }

    private var destinationsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Destinations")
                    .font(.system(size: 18, weight: .bold))
                Spacer()
                NavigationLink("See all") { EditView(trip: trip) }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TripStyle.blue)
            }

            if destinationDetails.isEmpty {
                Label("No destinations yet", systemImage: "mappin.and.ellipse")
                    .font(.system(size: 14))
                    .foregroundStyle(TripStyle.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(destinationDetails) { destination in
                            destinationCard(destination)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 20))
    }

    private func destinationCard(_ destination: DestinationDetails) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let assetName = destination.coverAssetName {
                    Image(assetName)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        TripStyle.panel
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 27, weight: .light))
                            .foregroundStyle(TripStyle.blue)
                    }
                }
            }
            .frame(width: 104, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 15))
            .accessibilityHidden(true)

            HStack(spacing: 4) {
                Text(destination.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(TripStyle.secondary)
            }

            Text(destination.dates)
                .font(.system(size: 12))
                .foregroundStyle(TripStyle.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(width: 104)
    }

    private var additionalDetails: some View {
        VStack(spacing: 1) {
            detailRow("Notes", subtitle: "Trip ideas, important info, links", icon: "note.text")
            detailRow("Checklist", subtitle: "0 items completed", icon: "checkmark.circle")

            VStack(spacing: 8) {
                detailRow("Budget", subtitle: budgetText.map { "0 of \($0)" } ?? "Budget not set", icon: "wallet.bifold")

                HStack(spacing: 12) {
                    ProgressView(value: 0)
                        .tint(TripStyle.blue)
                    Text("0%")
                        .font(.system(size: 12))
                        .foregroundStyle(TripStyle.secondary)
                }
                .padding(.leading, 52)
                .padding(.trailing, 16)
                .padding(.bottom, 14)
            }
        }
        .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 20))
    }

    private func detailRow(_ title: String, subtitle: String, icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 23))
                .foregroundStyle(TripStyle.blue)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(TripStyle.secondary)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TripStyle.secondary)
        }
        .padding(16)
    }

    private var tripNights: Int {
        let calendar = Calendar.current
        return max(0, calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: trip.startDate),
            to: calendar.startOfDay(for: trip.endDate)
        ).day ?? 0)
    }

    private var tripDays: Int { tripNights + 1 }

    private var tripDateText: String {
        "\(trip.startDate.formatted(.dateTime.day().month(.abbreviated).year())) – \(trip.endDate.formatted(.dateTime.day().month(.abbreviated).year()))"
    }

    private var budgetText: String? {
        trip.budgetAmount.map {
            $0.formatted(.currency(code: trip.budgetCurrencyCode ?? Locale.current.currency?.identifier ?? "USD").precision(.fractionLength(0)))
        }
    }

    private var status: String {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        if calendar.startOfDay(for: trip.startDate) > today { return "Upcoming" }
        return trip.endDate < today ? "Completed" : "In progress"
    }

    private var statusIcon: String {
        status == "Completed" ? "checkmark.circle" : "calendar"
    }

    private var destinationDetails: [DestinationDetails] {
        let destinations = trip.destinations.sorted {
            ($0.arrivalDate ?? $0.departureDate ?? .distantFuture)
                < ($1.arrivalDate ?? $1.departureDate ?? .distantFuture)
        }
        return destinations.enumerated().map { index, destination in
            let dates: String
            if let arrival = destination.arrivalDate, let departure = destination.departureDate {
                let arrivalText = Calendar.current.isDate(arrival, equalTo: departure, toGranularity: .month)
                    ? arrival.formatted(.dateTime.day())
                    : arrival.formatted(.dateTime.day().month(.abbreviated))
                dates = "\(arrivalText)–\(departure.formatted(.dateTime.day().month(.abbreviated)))"
            } else if let date = destination.arrivalDate ?? destination.departureDate {
                dates = date.formatted(.dateTime.day().month(.abbreviated))
            } else {
                dates = "Dates not set"
            }
            return DestinationDetails(
                id: index,
                name: destination.name,
                dates: dates,
                coverAssetName: destination.coverAssetName,
                searchQuery: [destination.name, destination.country].compactMap { $0 }.joined(separator: ", ")
            )
        }
    }

    private struct DestinationDetails: Identifiable {
        let id: Int
        let name: String
        let dates: String
        let coverAssetName: String?
        let searchQuery: String
    }
}

#Preview("Trip overview") {
    let container = try! ModelContainer(
        for: Trip.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let date: (Int) -> Date = {
        Calendar.current.date(from: DateComponents(year: 2027, month: 6, day: $0))!
    }
    let trip = Trip(
        name: "Summer Europe",
        tripDescription: nil,
        destinations: [
            Destination(name: "Rome", country: "Italy", arrivalDate: date(10), departureDate: date(14), coverAssetName: "Image 2"),
            Destination(name: "Santorini", country: "Greece", arrivalDate: date(14), departureDate: date(17), coverAssetName: "Image 1"),
            Destination(name: "Paris", country: "France", arrivalDate: date(17), departureDate: date(20))
        ],
        startDate: date(10),
        endDate: date(20),
        travelersCount: 2,
        coverAssetName: "Image 1",
        budgetAmount: 2400,
        budgetCurrencyCode: "EUR"
    )
    container.mainContext.insert(trip)
    return NavigationStack { ViewTripView(trip: trip) }
        .modelContainer(container)
}
