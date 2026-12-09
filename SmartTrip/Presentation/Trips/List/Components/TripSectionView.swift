import SwiftUI

struct TripSectionView: View {
    let title: String
    let trips: [TripPlan]
    let emptyIcon: String
    let emptyTitle: String
    let emptyMessage: String
    let onOpenTrip: (TripPlan) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(TripStyle.ink)

                Spacer()

                NavigationLink {
                    ScrollView {
                        VStack(spacing: 12) {
                            tripRows(trips)
                        }
                        .padding(24)
                    }
                    .frame(maxWidth: .infinity)
                    .background(TripStyle.background)
                    .navigationTitle(title)
                    .overlay {
                        if trips.isEmpty {
                            ContentUnavailableView(emptyTitle, systemImage: emptyIcon)
                        }
                    }
                } label: {
                    if !trips.isEmpty {
                        Text(L10n.text("See all"))
                            .font(.system(size: 14))
                    }
                }
            }

            if trips.isEmpty {
                TripEmptyState(icon: emptyIcon, title: emptyTitle, message: emptyMessage)
            } else {
                VStack(spacing: 12) {
                    tripRows(Array(trips.prefix(2)))
                }
            }
        }
    }

    private func tripRows(_ trips: [TripPlan]) -> some View {
        ForEach(trips) { trip in
            Button {
                onOpenTrip(trip)
            } label: {
                TripCard(trip: trip)
            }
            .buttonStyle(.plain)
        }
    }
}
