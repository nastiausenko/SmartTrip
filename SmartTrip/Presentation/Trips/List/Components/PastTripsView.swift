import SwiftUI

struct PastTripsView: View {
    let trips: [TripPlan]
    let onOpenTrip: (TripPlan) -> Void

    var body: some View {
        TripSectionView(
            title: L10n.text("Past trips"),
            trips: trips,
            emptyIcon: "photo",
            emptyTitle: L10n.text("No past trips yet"),
            emptyMessage: L10n.text("Your travel memories will appear here."),
            onOpenTrip: onOpenTrip,
        )
    }
}
