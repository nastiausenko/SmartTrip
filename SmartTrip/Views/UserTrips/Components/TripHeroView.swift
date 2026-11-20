import SwiftUI
import SwiftData

struct TripHeroView: View {
    let trip: Trip?
    let hasPastTrips: Bool
    let onCreateTrip: () -> Void
    let onEditTrip: (Trip) -> Void
    let onDeleteTrip: () -> Void

    var body: some View {
        Group {
            if let trip {
                if trip.modelContext != nil && !trip.isDeleted {
                    featuredTrip(trip)
                } else {
                    Color.clear
                }
            } else if hasPastTrips {
                memories
            } else {
                firstTrip
            }
        }
        .frame(height: 330)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }

    private var firstTrip: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            VStack(spacing: 10) {
                Text("No trips yet")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(TripStyle.ink)

                Text("Plan your first trip and keep\nall your destinations, places\nand notes in one place.")
                    .font(.system(size: 14))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(TripStyle.secondary)

                createButton("Create your first trip", filled: true)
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

            Text("Your travel memories")
                .font(.system(size: 23, weight: .bold))

            Text("Revisit your past adventures\nor plan a new one.")
                .font(.system(size: 15))

            createButton("Plan a new trip", filled: false)
                .padding(.top, 8)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { coverPhoto(named: "Image") }
    }

    private func featuredTrip(_ trip: Trip) -> some View {
        NavigationLink {
            ViewTripView(trip: trip)
        } label: {
            tripContent(trip)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            tripMenu(trip)
                .padding(18)
        }
    }

    private func tripContent(_ trip: Trip) -> some View {
        // ForEach can outlive the deleted models while SwiftUI removes the card.
        let destinationNames = trip.destinations.map(\.name)
        let coverAssetName = trip.coverAssetName ?? "Image"

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(status(for: trip))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isCurrent(trip) ? Color.teal : TripStyle.blue)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(.white, in: Capsule())

                Spacer()
            }

            Spacer()

            VStack(alignment: .leading, spacing: 5) {
                Text(trip.name)
                    .font(.system(size: 25, weight: .bold))

                Text(trip.tripDescription ?? "")
                    .font(.system(size: 15))

                Text("\(trip.startDate.formatted(.dateTime.day().month(.abbreviated))) – \(trip.endDate.formatted(.dateTime.day().month(.abbreviated).year()))")
                    .font(.system(size: 14))
            }
            .foregroundStyle(.white)

            HStack(spacing: 6) {
                ForEach(Array(destinationNames.prefix(3).enumerated()), id: \.offset) { destination in
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 19))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel(destination.element)
                }

                Spacer(minLength: 0)

                HStack(spacing: 12) {
                    Text("\(destinationNames.count) places")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .font(.system(size: 14))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(.white.opacity(0.2), in: Capsule())
            }
            .padding(.top, 12)
        }
        .padding(18)
        .background { coverPhoto(named: coverAssetName) }
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }

    private func tripMenu(_ trip: Trip) -> some View {
        Menu {
            Button("Edit", systemImage: "square.and.pencil") {
                onEditTrip(trip)
            }
            .tint(TripStyle.ink)

            Button("Delete", systemImage: "trash", role: .destructive, action: onDeleteTrip)
                .tint(.red)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(TripStyle.ink)
                .frame(width: 30, height: 30)
                .background(.white, in: Circle())
        }
        .accessibilityLabel("Trip options")
    }

    private func coverPhoto(named assetName: String) -> some View {
        GeometryReader { geometry in
            Image(assetName)
                .resizable()
                .scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .overlay {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.15), .black.opacity(0.85)],
                        startPoint: .top,
                        endPoint: .bottom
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

    private func isCurrent(_ trip: Trip) -> Bool {
        Calendar.current.startOfDay(for: trip.startDate) <= Calendar.current.startOfDay(for: Date())
    }

    private func status(for trip: Trip) -> String {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: trip.startDate)
        let end = calendar.startOfDay(for: trip.endDate)
        let today = calendar.startOfDay(for: Date())

        if isCurrent(trip) {
            let day = (calendar.dateComponents([.day], from: start, to: today).day ?? 0) + 1
            let total = (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
            return "Day \(day) of \(total)"
        }

        let days = calendar.dateComponents([.day], from: today, to: start).day ?? 0
        return days == 1 ? "In 1 day" : "In \(days) days"
    }
}
