import Foundation

enum TripRecordMapping {
    static func plan(from record: TripRecord) throws -> TripPlan {
        guard let id = record.stableID else { throw TripRepositoryError.invalidStoredIdentity }
        return TripPlan(
            id: id,
            name: record.name,
            tripDescription: record.tripDescription,
            destinations: try record.destinations.sorted {
                let lhs = $0.sortIndex ?? .max
                let rhs = $1.sortIndex ?? .max
                return lhs == rhs
                    ? ($0.stableID?.uuidString ?? "") < ($1.stableID?.uuidString ?? "")
                    : lhs < rhs
            }.map { try destination(from: $0) },
            startDate: record.startDate,
            endDate: record.endDate,
            travelersCount: record.travelersCount,
            coverAssetName: record.coverAssetName,
            coverPhotoData: record.coverPhotoData,
            budgetAmount: record.budgetAmount,
            budgetCurrencyCode: record.budgetCurrencyCode
        )
    }

    private static func destination(from record: DestinationRecord) throws -> DestinationPlan {
        guard let id = record.stableID else { throw TripRepositoryError.invalidStoredIdentity }
        let coordinate: GeographicCoordinate?
        if let latitude = record.latitude, let longitude = record.longitude {
            coordinate = GeographicCoordinate(latitude: latitude, longitude: longitude)
        } else {
            coordinate = nil
        }
        return DestinationPlan(
            id: id,
            name: record.name,
            country: record.country,
            arrivalDate: record.arrivalDate,
            departureDate: record.departureDate,
            coverAssetName: record.coverAssetName,
            coordinate: coordinate
        )
    }
}
