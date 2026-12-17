import SwiftUI

extension TripStatus {
    var color: Color {
        switch self {
        case .planning:
            Color(red: 0.47, green: 0.33, blue: 0.70)
        case .upcoming:
            Color(red: 0.14, green: 0.47, blue: 0.71)
        case .inProgress:
            Color(red: 0.22, green: 0.48, blue: 0.40)
        case .completed:
            Color(red: 0.57, green: 0.44, blue: 0.22)
        }
    }

    var backgroundColor: Color {
        switch self {
        case .planning:
            Color(red: 0.94, green: 0.92, blue: 0.97)
        case .upcoming:
            Color(red: 0.90, green: 0.95, blue: 0.98)
        case .inProgress:
            Color(red: 0.89, green: 0.95, blue: 0.93)
        case .completed:
            Color(red: 0.96, green: 0.94, blue: 0.87)
        }
    }
}
