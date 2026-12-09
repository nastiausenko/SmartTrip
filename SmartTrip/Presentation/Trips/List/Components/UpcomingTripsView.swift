import SwiftUI

struct UpcomingTripsView: View {
    let trips: [TripPlan]
    var hasCurrentTrip = false
    let onOpenTrip: (TripPlan) -> Void

    var body: some View {
        TripSectionView(
            title: L10n.text("Upcoming trips"),
            trips: trips,
            emptyIcon: "calendar",
            emptyTitle: L10n.text("No upcoming trips"),
            emptyMessage: hasCurrentTrip
                ? L10n.text("Add another trip to keep\nexploring the world.")
                : L10n.text("Time to plan your next adventure!"),
            onOpenTrip: onOpenTrip,
        )
    }
}
