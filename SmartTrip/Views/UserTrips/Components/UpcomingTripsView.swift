import SwiftUI

struct UpcomingTripsView: View {
    let trips: [Trip]
    var hasCurrentTrip = false

    var body: some View {
        TripSectionView(
            title: "Upcoming trips",
            trips: trips,
            emptyIcon: "calendar",
            emptyTitle: "No upcoming trips",
            emptyMessage: hasCurrentTrip
                ? "Add another trip to keep\nexploring the world."
                : "Time to plan your next adventure!"
        )
    }
}
