import Foundation
import SwiftData

extension TripSchemaV2 {
    @Model
    class Place {
        var name: String
        var latitude: Double
        var longtitude: Double
        var category: Category
        
        init(name: String, latitude: Double, longtitude: Double, category: Category) {
            self.name = name
            self.latitude = latitude
            self.longtitude = longtitude
            self.category = category
        }
    }
}

typealias PlaceRecord = TripSchemaV5.Place

enum Category: String, Codable, CaseIterable {
    case landmark, museum, nature, food, cafe, shopping, enterteinment, nightlife, viewpoint
}
