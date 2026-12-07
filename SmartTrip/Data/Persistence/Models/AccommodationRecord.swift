import Foundation
import SwiftData

@Model
final class AccommodationRecord {
    var id: UUID
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var providerPlaceID: String?
    var destination: DestinationRecord?

    init(_ accommodation: Accommodation) {
        id = accommodation.id
        name = accommodation.name
        address = accommodation.address
        latitude = accommodation.coordinate.latitude
        longitude = accommodation.coordinate.longitude
        providerPlaceID = accommodation.providerPlaceID
    }
}
