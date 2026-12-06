import SwiftUI

struct UpcomingTripsView: View {
    let trips: [TripPlan]
    var hasCurrentTrip = false
    let onOpenTrip: (TripPlan) -> Void

    var body: some View {
        TripSectionView(
            title: "Upcoming trips",
            trips: trips,
            emptyIcon: "calendar",
            emptyTitle: "No upcoming trips",
            emptyMessage: hasCurrentTrip
                ? "Add another trip to keep\nexploring the world."
                : "Time to plan your next adventure!",
            onOpenTrip: onOpenTrip
        )
    }
}
