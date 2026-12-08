import SwiftUI

extension PlacePriority {
    var title: String {
        switch self {
        case .mustVisit: "Must visit"
        case .wantToVisit: "Want to visit"
        case .optional: "Optional"
        }
    }

    var systemImage: String {
        switch self {
        case .mustVisit: "star.fill"
        case .wantToVisit: "heart.fill"
        case .optional: "bookmark"
        }
    }

    var color: Color {
        switch self {
        case .mustVisit: .orange
        case .wantToVisit: TripStyle.blue
        case .optional: TripStyle.secondary
        }
    }
}
