import SwiftUI

extension PlacePriority {
    var title: String {
        switch self {
        case .mustVisit: L10n.text("Must visit")
        case .wantToVisit: L10n.text("Want to visit")
        case .optional: L10n.text("Optional")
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
        case .mustVisit: .yellow
        case .wantToVisit: .pink
        case .optional: .gray
        }
    }
}
