import Foundation

enum PlaceRecordMapping {
    static func place(from record: PlaceRecord, destinationID: UUID) throws -> SavedPlace {
        guard let id = record.stableID else {
            throw TripRepositoryError.invalidStoredIdentity
        }

        let place = SavedPlace(
            id: id,
            destinationID: destinationID,
            name: record.name,
            address: record.address,
            coordinate: GeographicCoordinate(
                latitude: record.latitude,
                longitude: record.longitude
            ),
            category: record.categoryCode
                .flatMap(PlaceCategory.init(rawValue:))
                ?? category(from: record.category),
            priority: record.priorityCode
                .flatMap(PlacePriority.init(rawValue:))
                ?? .wantToVisit,
            tags: record.tags ?? [],
            providerPlaceID: record.providerPlaceID
        )

        try place.validate()
        return place
    }

    static func record(from place: SavedPlace) -> PlaceRecord {
        PlaceRecord(
            id: place.id,
            name: place.name.trimmingCharacters(in: .whitespacesAndNewlines),
            latitude: place.coordinate.latitude,
            longitude: place.coordinate.longitude,
            category: legacyCategory(from: place.category),
            categoryCode: place.category.rawValue,
            priorityCode: place.priority.rawValue,
            address: place.address,
            tags: normalizedTags(place.tags),
            providerPlaceID: place.providerPlaceID
        )
    }

    static func update(_ record: PlaceRecord, from place: SavedPlace) {
        record.name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        record.latitude = place.coordinate.latitude
        record.longitude = place.coordinate.longitude
        record.category = legacyCategory(from: place.category)
        record.categoryCode = place.category.rawValue
        record.priorityCode = place.priority.rawValue
        record.address = place.address
        record.tags = normalizedTags(place.tags)
        record.providerPlaceID = place.providerPlaceID
    }

    static func category(from legacyCategory: Category) -> PlaceCategory {
        switch legacyCategory {
        case .enterteinment:
            return .entertainment
        default:
            return PlaceCategory(rawValue: legacyCategory.rawValue) ?? .other
        }
    }

    private static func legacyCategory(from category: PlaceCategory) -> Category {
        switch category {
        case .entertainment:
            return .enterteinment
        case .other:
            return .landmark
        default:
            return Category(rawValue: category.rawValue) ?? .landmark
        }
    }

    private static func normalizedTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()

        return tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { seen.insert($0.lowercased()).inserted }
    }
}
