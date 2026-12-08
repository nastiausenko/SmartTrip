import Foundation
import SwiftData

extension TripSchemaV2 {
    @Model
    class Destination {
        var stableID: UUID?
        var sortIndex: Int?
        var latitude: Double?
        var longitude: Double?
        var name: String
        @Relationship(deleteRule: .cascade) var places: [Place]
        var country: String?
        var arrivalDate: Date?
        var departureDate: Date?
        var coverAssetName: String?
        
        init(
            id: UUID = UUID(),
            name: String,
            places: [Place] = [],
            country: String? = nil,
            arrivalDate: Date? = nil,
            departureDate: Date? = nil,
            coverAssetName: String? = nil,
            sortIndex: Int? = nil,
            latitude: Double? = nil,
            longitude: Double? = nil
        ) {
            self.stableID = id
            self.sortIndex = sortIndex
            self.latitude = latitude
            self.longitude = longitude
            self.name = name
            self.places = places
            self.country = country
            self.arrivalDate = arrivalDate
            self.departureDate = departureDate
            self.coverAssetName = coverAssetName
        }
    }
}

typealias DestinationRecord = TripSchemaV5.Destination
