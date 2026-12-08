import Foundation

enum PlaceCategory: String, Codable, CaseIterable, Identifiable {
    case landmark
    case museum
    case nature
    case food
    case cafe
    case shopping
    case entertainment
    case nightlife
    case viewpoint
    case other

    var id: String { rawValue }
}
