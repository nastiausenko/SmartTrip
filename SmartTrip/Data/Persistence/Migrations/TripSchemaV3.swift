import SwiftData

enum TripSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] {
        TripSchemaV2.models + [ChecklistRecord.self, ChecklistItemRecord.self]
    }
}
