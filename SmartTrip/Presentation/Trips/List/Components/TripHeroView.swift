import SwiftUI
import UIKit

struct TripHeroView: View {
    let trip: TripPlan?
    let hasPastTrips: Bool
    let onCreateTrip: () -> Void
    let onOpenTrip: (TripPlan) -> Void
    let onEditTrip: (TripPlan) -> Void
    let onDeleteTrip: () -> Void

    var body: some View {
        Group {
            if let trip {
                featuredTrip(trip)
            } else if hasPastTrips {
                memories
            } else {
                firstTrip
            }
        }
        .frame(height: 290)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .tripShadow()
    }

    private var firstTrip: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            VStack(spacing: 10) {
                Text(L10n.text("No trips yet"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(TripStyle.ink)

                Text(L10n.text("Plan your first trip and keep\nall your destinations, places\nand notes in one place."))
                    .font(.system(size: 14))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(TripStyle.secondary)

                createButton(L10n.text("Create your first trip"), filled: true)
                    .padding(.top, 4)
            }
            .padding(20)
        }
        .background {
            GeometryReader { geometry in
                Image("create_trip")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
            }
            .allowsHitTesting(false)
        }
    }

    private var memories: some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer()

            Text(L10n.text("Your travel memories"))
                .font(.system(size: 23, weight: .bold))

            Text(L10n.text("Revisit your past adventures\nor plan a new one."))
                .font(.system(size: 15))

            createButton(L10n.text("Plan a new trip"), filled: false)
                .padding(.top, 8)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { coverPhoto(named: "Image") }
    }

    private func featuredTrip(_ trip: TripPlan) -> some View {
        Button {
            onOpenTrip(trip)
        } label: {
            tripContent(trip)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            tripMenu(trip)
                .padding(11)
        }
    }

    private func tripContent(_ trip: TripPlan) -> some View {
        let destinationNames = trip.destinations.map(\.name)
        let coverAssetName = trip.coverAssetName ?? "Image"

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                HStack {
                    TripStatusBadge(
                        status: TripSchedule().status(for: trip, now: Date()),
                        title: status(for: trip),
                    )

                    Spacer()
                }

                Spacer()
            }

            Spacer()

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(trip.name)
                        .font(.system(size: 25, weight: .bold))
                        .lineLimit(2)

                    if let description = trip.tripDescription,
                       !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    {
                        Text(description)
                            .font(.system(size: 15))
                            .lineLimit(2)
                    }

                    Text(
                        TripDateFormatting.range(
                            start: TripSchedule().availableRange(for: trip).start,
                            end: TripSchedule().availableRange(for: trip).end,
                        ),
                    )
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.9))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    Text(L10n.count("%lld places", destinationNames.count))

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(.white.opacity(0.2), in: Capsule())
                .fixedSize()
            }
        }
        .padding(18)
        .background { coverPhoto(named: coverAssetName, data: trip.coverPhotoData) }
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }

    private func tripMenu(_ trip: TripPlan) -> some View {
        TripOptionsMenu(
            tripName: trip.name,
            startDate: trip.startDate,
            endDate: trip.endDate,
            onEdit: { onEditTrip(trip) },
            onDelete: onDeleteTrip,
            showsBackground: true,
        )
    }

    private func coverPhoto(named assetName: String, data: Data? = nil) -> some View {
        GeometryReader { geometry in
            Group {
                if let data, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable()
                } else {
                    Image(assetName).resizable()
                }
            }
            .scaledToFill()
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .overlay {
                LinearGradient(
                    colors: [.clear, .black.opacity(0.15), .black.opacity(0.85)],
                    startPoint: .top,
                    endPoint: .bottom,
                )
            }
        }
        .allowsHitTesting(false)
    }

    private func createButton(_ title: String, filled: Bool) -> some View {
        Button(action: onCreateTrip) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .light))
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
            }
            .frame(maxWidth: filled ? .infinity : nil)
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .foregroundStyle(filled ? .white : TripStyle.blue)
            .background(filled ? TripStyle.blue : TripStyle.panel, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func isCurrent(_ trip: TripPlan) -> Bool {
        TripSchedule().status(for: trip, now: Date()) == .inProgress
    }

    private func status(for trip: TripPlan) -> String {
        let schedule = TripSchedule()
        let now = Date()
        switch schedule.status(for: trip, now: now) {
        case .planning:
            return L10n.text("Planning")
        case .completed:
            return L10n.text("Completed")
        case .inProgress:
            if let day = schedule.currentDay(of: trip, now: now),
               let total = schedule.days(for: trip)
            {
                return L10n.format("Day %@ of %@", String(describing: day), String(describing: total))
            }
            return L10n.text("In progress")
        case .upcoming:
            guard let start = schedule.availableRange(for: trip).start else { return L10n.text("Planning") }
            return TripDateFormatting.countdown(to: start, now: now, calendar: schedule.calendar)
        }
    }
}
