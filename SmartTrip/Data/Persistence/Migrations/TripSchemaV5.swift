import Foundation
import SwiftData

enum TripSchemaV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)
    static var models: [any PersistentModel.Type] {
        [
            Trip.self,
            Destination.self,
            Place.self,
            Note.self,
            ChecklistRecord.self,
            ChecklistItemRecord.self,
            AccommodationRecord.self,
        ]
    }
}

extension TripSchemaV5 {
    @Model
    class Trip {
        var stableID: UUID?
        var name: String
        var tripDescription: String?
        var startDate: Date?
        var endDate: Date?
        @Relationship(deleteRule: .cascade) var destinations: [Destination]
        var travelersCount: Int
        var coverAssetName: String?
        @Attribute(.externalStorage) var coverPhotoData: Data?
        var budgetAmount: Double?
        var budgetCurrencyCode: String?
        @Relationship(deleteRule: .cascade) var notes: [Note]

        init(
            id: UUID = UUID(),
            name: String,
            tripDescription: String?,
            destinations: [Destination] = [],
            startDate: Date? = nil,
            endDate: Date? = nil,
            travelersCount: Int,
            coverAssetName: String? = nil,
            coverPhotoData: Data? = nil,
            budgetAmount: Double? = nil,
            budgetCurrencyCode: String? = nil,
            notes: [Note] = [],
        ) {
            stableID = id
            self.name = name
            self.tripDescription = tripDescription
            self.startDate = startDate
            self.endDate = endDate
            self.destinations = destinations
            self.travelersCount = travelersCount
            self.coverAssetName = coverAssetName
            self.coverPhotoData = coverPhotoData
            self.budgetAmount = budgetAmount
            self.budgetCurrencyCode = budgetCurrencyCode
            self.notes = notes
        }
    }
}

extension TripSchemaV5 {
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

extension TripSchemaV5 {
    @Model
    class Destination {
        var stableID: UUID?
        var sortIndex: Int?
        var latitude: Double?
        var longitude: Double?
        @Relationship(deleteRule: .cascade, inverse: \AccommodationRecord.destination)
        var accommodation: AccommodationRecord?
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
            longitude: Double? = nil,
        ) {
            stableID = id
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

extension TripSchemaV5 {
    @Model
    class Place {
        var stableID: UUID?
        var name: String
        var latitude: Double

        @Attribute(originalName: "longtitude")
        var longitude: Double

        /// Legacy category retained for migration.
        var category: Category

        var categoryCode: String?
        var priorityCode: String?
        var address: String?
        var tags: [String]?
        var providerPlaceID: String?

        init(
            id: UUID = UUID(),
            name: String,
            latitude: Double,
            longitude: Double,
            category: Category,
            categoryCode: String? = nil,
            priorityCode: String? = nil,
            address: String? = nil,
            tags: [String] = [],
            providerPlaceID: String? = nil,
        ) {
            stableID = id
            self.name = name
            self.latitude = latitude
            self.longitude = longitude
            self.category = category
            self.categoryCode = categoryCode
            self.priorityCode = priorityCode
            self.address = address
            self.tags = tags
            self.providerPlaceID = providerPlaceID
        }
    }
}

extension TripSchemaV5 {
    @Model
    class Note {
        var text: String

        init(text: String) {
            self.text = text
        }
    }
}
