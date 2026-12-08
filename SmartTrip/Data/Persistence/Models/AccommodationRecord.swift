import Foundation
import SwiftData

extension TripSchemaV4 {
    @Model
    final class AccommodationRecord {
        var id: UUID
        var name: String
        var address: String
        var latitude: Double
        var longitude: Double
        var providerPlaceID: String?
        var destination: Destination?

        init(_ accommodation: Accommodation) {
            id = accommodation.id
            name = accommodation.name
            address = accommodation.address
            latitude = accommodation.coordinate.latitude
            longitude = accommodation.coordinate.longitude
            providerPlaceID = accommodation.providerPlaceID
        }
    }
}

typealias AccommodationRecord = TripSchemaV5.AccommodationRecord
