import Foundation
import SwiftData

enum TripMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [TripSchemaV1.self, TripSchemaV2.self, TripSchemaV3.self, TripSchemaV4.self] }

    static var stages: [MigrationStage] {
        [.custom(
            fromVersion: TripSchemaV1.self,
            toVersion: TripSchemaV2.self,
            willMigrate: nil,
            didMigrate: { context in
                let trips = try context.fetch(FetchDescriptor<TripSchemaV2.Trip>())
                for trip in trips {
                    if trip.stableID == nil { trip.stableID = UUID() }

                    // The original schema did not persist route order. Preserve its date-based presentation once.
                    let destinations = trip.destinations.enumerated().sorted {
                        let lhs = $0.element.arrivalDate ?? $0.element.departureDate ?? .distantFuture
                        let rhs = $1.element.arrivalDate ?? $1.element.departureDate ?? .distantFuture
                        return lhs == rhs ? $0.offset < $1.offset : lhs < rhs
                    }
                    for (index, destination) in destinations.enumerated() {
                        destination.element.sortIndex = index
                    }
                }
                for destination in try context.fetch(FetchDescriptor<TripSchemaV2.Destination>()) {
                    if destination.stableID == nil { destination.stableID = UUID() }
                }
                try context.save()
            }
        ), .lightweight(fromVersion: TripSchemaV2.self, toVersion: TripSchemaV3.self),
           .lightweight(fromVersion: TripSchemaV3.self, toVersion: TripSchemaV4.self)]
    }
}
