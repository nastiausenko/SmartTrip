import Foundation
import SwiftData

enum TripMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            TripSchemaV1.self,
            TripSchemaV2.self,
            TripSchemaV3.self,
            TripSchemaV4.self,
            TripSchemaV5.self, TripSchemaV6.self, TripSchemaV7.self
        ]
    }
    
    static var stages: [MigrationStage] {
        [
            .custom(
                fromVersion: TripSchemaV1.self,
                toVersion: TripSchemaV2.self,
                willMigrate: nil,
                didMigrate: { context in
                    let trips = try context.fetch(
                        FetchDescriptor<TripSchemaV2.Trip>()
                    )
                    
                    for trip in trips {
                        if trip.stableID == nil {
                            trip.stableID = UUID()
                        }
                        
                        let destinations = trip.destinations.enumerated().sorted {
                            let lhs = $0.element.arrivalDate
                            ?? $0.element.departureDate
                            ?? .distantFuture
                            
                            let rhs = $1.element.arrivalDate
                            ?? $1.element.departureDate
                            ?? .distantFuture
                            
                            return lhs == rhs
                            ? $0.offset < $1.offset
                            : lhs < rhs
                        }
                        
                        for (index, destination) in destinations.enumerated() {
                            destination.element.sortIndex = index
                        }
                    }
                    
                    let destinations = try context.fetch(
                        FetchDescriptor<TripSchemaV2.Destination>()
                    )
                    
                    for destination in destinations {
                        if destination.stableID == nil {
                            destination.stableID = UUID()
                        }
                    }
                    
                    try context.save()
                }
            ),
            
                .lightweight(
                    fromVersion: TripSchemaV2.self,
                    toVersion: TripSchemaV3.self
                ),
            
                .lightweight(
                    fromVersion: TripSchemaV3.self,
                    toVersion: TripSchemaV4.self
                ),
            
                .custom(
                    fromVersion: TripSchemaV4.self,
                    toVersion: TripSchemaV5.self,
                    willMigrate: nil,
                    didMigrate: { context in
                        let places = try context.fetch(
                            FetchDescriptor<TripSchemaV5.Place>()
                        )
                        
                        for place in places {
                            if place.stableID == nil {
                                place.stableID = UUID()
                            }
                            
                            if place.categoryCode == nil {
                                place.categoryCode = place.category == .enterteinment
                                ? "entertainment"
                                : place.category.rawValue
                            }
                            
                            if place.priorityCode == nil {
                                place.priorityCode = "wantToVisit"
                            }
                            
                            if place.tags == nil {
                                place.tags = []
                            }
                        }
                        
                        try context.save()
                    }
                ),
            .lightweight(fromVersion: TripSchemaV5.self, toVersion: TripSchemaV6.self),
            .lightweight(fromVersion: TripSchemaV6.self, toVersion: TripSchemaV7.self)
        ]
    }
}
