import SwiftUI

extension TripStatus {
    var color: Color {
        switch self {
        case .planning: .purple
        case .upcoming: TripStyle.blue
        case .inProgress: .teal
        case .completed: .gray
        }
    }
}
