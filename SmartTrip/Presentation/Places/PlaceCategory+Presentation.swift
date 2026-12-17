import SwiftUI

extension PlaceCategory {
    var title: String {
        switch self {
        case .landmark: L10n.text("Landmarks")
        case .museum: L10n.text("Museums")
        case .nature: L10n.text("Nature")
        case .food: L10n.text("Restaurants")
        case .cafe: L10n.text("Cafés")
        case .shopping: L10n.text("Shopping")
        case .entertainment: L10n.text("Entertainment")
        case .nightlife: L10n.text("Nightlife")
        case .viewpoint: L10n.text("Viewpoints")
        case .other: L10n.text("Other")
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
