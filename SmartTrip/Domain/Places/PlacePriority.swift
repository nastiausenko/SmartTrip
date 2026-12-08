import Foundation

enum PlacePriority: String, Codable, CaseIterable, Identifiable {
    case mustVisit
    case wantToVisit
    case optional

    var id: String { rawValue }
}
