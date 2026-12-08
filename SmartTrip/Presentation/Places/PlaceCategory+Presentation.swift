import SwiftUI

extension PlaceCategory {
    var title: String {
        switch self {
        case .landmark: "Landmarks"
        case .museum: "Museums"
        case .nature: "Nature"
        case .food: "Restaurants"
        case .cafe: "Cafés"
        case .shopping: "Shopping"
        case .entertainment: "Entertainment"
        case .nightlife: "Nightlife"
        case .viewpoint: "Viewpoints"
        case .other: "Other"
        }
    }

    var systemImage: String {
        switch self {
        case .landmark: "building.columns"
        case .museum: "building.columns.circle"
        case .nature: "leaf"
        case .food: "fork.knife"
        case .cafe: "cup.and.saucer"
        case .shopping: "bag"
        case .entertainment: "theatermasks"
        case .nightlife: "moon.stars"
        case .viewpoint: "binoculars"
        case .other: "mappin.and.ellipse"
        }
    }
}
