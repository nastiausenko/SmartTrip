//
//  ViewTripView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.11.2026.
//
import SwiftUI
import UIKit

struct ViewTripView: View {
    @State private var geographicNames = GeographicNamesModel()
    @Environment(\.placeEnrichmentRepository) private var enrichment
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var showEditTrip = false
    @State private var showDestinations = false
    @State private var showChecklists = false
    @State private var destinationToViewID: UUID?
    @State private var showDeleteConfirmation = false
    @State private var tripNameToDelete = ""
    @State private var showDeleteError = false
    @State private var deleteErrorMessage = ""
    let trip: TripPlan
    let repository: any TripRepository
    let onChecklistChange: () -> Void
    let locationSearchService: any LocationSearchService
    let onSaveTrip: (TripPlan) throws -> Void
    let onDeleteTrip: (UUID) throws -> Void

    var body: some View {
        VStack(spacing: 0) {
            Group {
                header

                ScrollView {
                    VStack(spacing: 14) {
                        tripCover
                        tripSummary
                        destinationsSection

                        TripRouteMap(
                            destinations: trip.destinations
                                .map {
                                    var copy = $0; copy.name = geographicNames.name(.destinationName($0)); return copy
                                },
                        )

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
        .task(id: "\(trip.destinations.hashValue):\(locale.identifier)") {
            await geographicNames.load(
                trip.destinations.map { .destinationName($0) },
                language: locale.language.languageCode?.identifier ?? "en",
                repository: enrichment,
            )
        }
        .preference(key: TripTabBarHiddenKey.self, value: true)
        .navigationDestination(isPresented: $showEditTrip) {
            EditView(trip: trip, locationSearchService: locationSearchService, onSaveTrip: onSaveTrip)
        }
        .navigationDestination(isPresented: $showDestinations) {
            DestinationsView(
                trip: trip,
                repository: repository,
                onChecklistChange: onChecklistChange,
                locationSearchService: locationSearchService,
                onSaveTrip: onSaveTrip,
            )
        }
        .navigationDestination(isPresented: $showChecklists) {
            ChecklistsView(tripID: trip.id, repository: repository, onChange: onChecklistChange)
        }
        .navigationDestination(item: $destinationToViewID) { id in
            DestinationDetailsView(
                trip: trip,
                destinationID: id,
                repository: repository,
                locationSearchService: locationSearchService,
                onSaveTrip: onSaveTrip,
                onChange: onChecklistChange,
            )
        }
        .alert(L10n.text("Are you sure?"), isPresented: $showDeleteConfirmation) {
            Button(L10n.text("Delete"), role: .destructive, action: removeTrip).foregroundStyle(.red).tint(.red)
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.format("Delete \"%@\"? This action cannot be undone.", String(describing: tripNameToDelete)))
        }
        .alert(L10n.text("Couldn't delete trip"), isPresented: $showDeleteError) {
            Button("OK", role: .cancel) {}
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
            .accessibilityLabel(L10n.text("Back"))

            Spacer()

            TripOptionsMenu(
                tripName: trip.name,
                startDate: trip.startDate,
                endDate: trip.endDate,
                onEdit: { showEditTrip = true },
                onDelete: {
                    tripNameToDelete = trip.name
                    showDeleteConfirmation = true
                },
            )
        }
        .font(.system(size: 21))
        .foregroundStyle(TripStyle.secondary)
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func removeTrip() {
        do {
            try onDeleteTrip(trip.id)
            dismiss()
        } catch {
            deleteErrorMessage = L10n.error(error)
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
                        endPoint: .bottom,
                    )
                }
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                Text(trip.name)
                    .font(.system(size: 27, weight: .bold))

                Label(tripDateSummary, systemImage: "calendar")
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .padding(18)
        }
        .frame(height: 210)
        .overlay(alignment: .topLeading) {
            TripStatusBadge(
                status: TripSchedule().status(for: trip, now: Date()),
                title: status,
                icon: statusIcon,
            )
            .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private var tripSummary: some View {
        HStack(spacing: 0) {
            summaryItem(
                "person.2",
                value: trip.travelersCount.formatted(.number.locale(L10n.locale)),
                title: L10n.text("Travelers"),
            )
            summaryDivider
            summaryItem(
                "mappin.and.ellipse",
                value: trip.destinations.count.formatted(.number.locale(L10n.locale)),
                title: L10n.text("Destinations"),
            )
            summaryDivider
            summaryItem(
                "bed.double",
                value: tripNights.map { $0.formatted(.number.locale(L10n.locale)) } ?? "—",
                title: L10n.text("Nights"),
            )
            summaryDivider
            summaryItem("wallet.bifold", value: budgetText ?? "—", title: L10n.text("Budget"))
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
                Text(L10n.text("Destinations"))
                    .font(.system(size: 18, weight: .bold))
                Spacer()
                Button(L10n.text("See all")) { showDestinations = true }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TripStyle.blue)
            }

            if destinationDetails.isEmpty {
                Label(L10n.text("No destinations yet"), systemImage: "mappin.and.ellipse")
                    .font(.system(size: 14))
                    .foregroundStyle(TripStyle.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(destinationDetails) { destination in
                            Button { destinationToViewID = destination.id } label: {
                                destinationCard(destination)
                            }.buttonStyle(.plain)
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
                        Image(systemName: "camera")
                            .font(.system(size: 27, weight: .light))
                            .foregroundStyle(TripStyle.blue)
                    }
                }
            }
            .frame(width: 104, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 15))
            .commonsPhoto(trip.destinations.first { $0.id == destination.id }.flatMap { .destination($0) })
            .clipShape(RoundedRectangle(cornerRadius: 15))

            HStack(spacing: 4) {
                Text(
                    trip.destinations.first { $0.id == destination.id }
                        .map { geographicNames.name(.destinationName($0)) } ?? destination.name,
                )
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
            TripDetailRow(
                title: L10n.text("Notes"),
                subtitle: L10n.text("Trip ideas, important info, links"),
                icon: "note.text",
            )

            Button {
                showChecklists = true
            } label: {
                TripDetailRow(
                    title: L10n.text("Checklists"),
                    subtitle: L10n.count(
                        "%lld checklists",
                        trip.checklists.count,
                    ),
                    icon: "checklist",
                )
            }
            .buttonStyle(.plain)

            BudgetNavigationCard(trip: trip)
        }
        .background(
            .white.opacity(0.85),
            in: RoundedRectangle(cornerRadius: 20),
        )
    }

    private var tripNights: Int? {
        TripSchedule().nights(for: trip)
    }

    private var tripDateSummary: String {
        let dates = TripDateFormatting.range(
            start: TripSchedule().availableRange(for: trip).start,
            end: TripSchedule().availableRange(for: trip).end,
        )
        guard let days = TripSchedule().days(for: trip) else {
            return dates
        }
        return L10n.format("%@ · %@ days", String(describing: dates), String(describing: days))
    }

    private var budgetText: String? {
        trip.budgetAmount.map {
            $0
                .formatted(
                    .currency(code: trip.budgetCurrencyCode ?? Locale.current.currency?.identifier ?? "USD")
                        .precision(.fractionLength(0)).locale(L10n.locale),
                )
        }
    }

    private var status: String {
        switch TripSchedule().status(for: trip, now: Date()) {
        case .planning: L10n.text("Planning")
        case .upcoming: L10n.text("Upcoming")
        case .inProgress: L10n.text("In progress")
        case .completed: L10n.text("Completed")
        }
    }

    private var statusIcon: String {
        status == L10n.text("Completed") ? "checkmark.circle" : "calendar"
    }

    private var destinationDetails: [DestinationDetails] {
        trip.destinations.map { destination in
            let dates: String
            if let arrival = destination.arrivalDate, let departure = destination.departureDate {
                let arrivalText = Calendar.current.isDate(arrival, equalTo: departure, toGranularity: .month)
                    ? arrival.formatted(.dateTime.day().locale(L10n.locale))
                    : arrival.formatted(.dateTime.day().month(.abbreviated).locale(L10n.locale))
                dates = "\(arrivalText)–\(departure.formatted(.dateTime.day().month(.abbreviated).locale(L10n.locale)))"
            } else if let date = destination.arrivalDate ?? destination.departureDate {
                dates = date.formatted(.dateTime.day().month(.abbreviated).locale(L10n.locale))
            } else {
                dates = L10n.text("Dates not set")
            }
            return DestinationDetails(
                id: destination.id,
                name: destination.name,
                dates: dates,
                coverAssetName: destination.coverAssetName,
            )
        }
    }

    private struct DestinationDetails: Identifiable {
        let id: UUID
        let name: String
        let dates: String
        let coverAssetName: String?
    }
}

#if DEBUG
    #Preview("Trip overview") {
        let date: (Int) -> Date? = {
            Calendar.current.date(from: DateComponents(year: 2027, month: 6, day: $0))
        }
        let trip = TripPlan(
            name: "Summer Europe",
            tripDescription: nil,
            destinations: [
                DestinationPlan(
                    name: "Rome",
                    country: "Italy",
                    arrivalDate: date(10),
                    departureDate: date(14),
                    coverAssetName: "Image 2",
                ),
                DestinationPlan(
                    name: "Santorini",
                    country: "Greece",
                    arrivalDate: date(14),
                    departureDate: date(17),
                    coverAssetName: "Image 1",
                ),
                DestinationPlan(name: "Paris", country: "France", arrivalDate: date(17), departureDate: date(20)),
            ],
            startDate: date(10),
            endDate: date(20),
            travelersCount: 2,
            coverAssetName: "Image 1",
            budgetAmount: 2400,
            budgetCurrencyCode: "EUR",
        )
        return NavigationStack {
            ViewTripView(
                trip: trip,
                repository: PreviewTripRepository(trips: [trip]),
                onChecklistChange: {},
                locationSearchService: PreviewLocationSearchService(),
                onSaveTrip: { _ in },
                onDeleteTrip: { _ in },
            )
        }
    }
#endif
