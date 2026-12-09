import SwiftUI

extension TripStatus {
    var color: Color {
        switch self {
        case .planning:
            Color(red: 0.55, green: 0.36, blue: 0.96)
        case .upcoming:
            TripStyle.blue
        case .inProgress:
            Color(red: 0.02, green: 0.59, blue: 0.41)
        case .completed:
            Color(red: 0.39, green: 0.45, blue: 0.55)
        }
    }
    
    var backgroundColor: Color {
        switch self {
        case .planning:
            Color(red: 0.93, green: 0.89, blue: 0.99)
        case .upcoming:
            Color(red: 0.88, green: 0.94, blue: 1.00)
        case .inProgress:
            Color(red: 0.82, green: 0.98, blue: 0.90)
        case .completed:
            Color(red: 0.89, green: 0.91, blue: 0.94)
        }
    }
}
