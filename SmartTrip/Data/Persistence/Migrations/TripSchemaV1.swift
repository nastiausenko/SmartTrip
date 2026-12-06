import Foundation
import SwiftData

enum TripSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [Trip.self, Destination.self, Place.self, Note.self] }

    @Model
    class Trip {
        var name: String
        var tripDescription: String?
        var startDate: Date
        var endDate: Date
        @Relationship(deleteRule: .cascade) var destinations: [Destination]
        var travelersCount: Int
        var coverAssetName: String?
        @Attribute(.externalStorage) var coverPhotoData: Data?
        var budgetAmount: Double?
        var budgetCurrencyCode: String?
        @Relationship(deleteRule: .cascade) var notes: [Note]
        
        init(
            name: String,
            tripDescription: String?,
            destinations: [Destination] = [],
            startDate: Date,
            endDate: Date,
            travelersCount: Int,
            coverAssetName: String? = nil,
            coverPhotoData: Data? = nil,
            budgetAmount: Double? = nil,
            budgetCurrencyCode: String? = nil,
            notes: [Note] = []
        ) {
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

    @Model
    class Destination {
        var name: String
        @Relationship(deleteRule: .cascade) var places: [Place]
        var country: String?
        var arrivalDate: Date?
        var departureDate: Date?
        var coverAssetName: String?
        
        init(
            name: String,
            places: [Place] = [],
            country: String? = nil,
            arrivalDate: Date? = nil,
            departureDate: Date? = nil,
            coverAssetName: String? = nil
        ) {
            self.name = name
            self.places = places
            self.country = country
            self.arrivalDate = arrivalDate
            self.departureDate = departureDate
            self.coverAssetName = coverAssetName
        }
    }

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

    @Model
    class Note {
        var text: String
        
        init(text: String) {
            self.text = text
        }
    }

}
