import SwiftUI

struct PastTripsView: View {
    let trips: [Trip]

    var body: some View {
        TripSectionView(
            title: "Past trips",
            trips: trips,
            emptyIcon: "photo",
            emptyTitle: "No past trips yet",
            emptyMessage: "Your travel memories will appear here."
        )
    }
}
