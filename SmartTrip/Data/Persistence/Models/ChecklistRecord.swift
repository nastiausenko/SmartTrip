import Foundation
import SwiftData

@Model
final class ChecklistRecord {
    var stableID: UUID
    var tripID: UUID
    var name: String
    var checklistDescription: String
    var typeRawValue: String
    var sortIndex: Int
    @Relationship(deleteRule: .cascade) var items: [ChecklistItemRecord]
    init(id: UUID, tripID: UUID, name: String, description: String, type: String, sortIndex: Int) {
        stableID = id; self.tripID = tripID; self.name = name
        checklistDescription = description; typeRawValue = type; self.sortIndex = sortIndex; items = []
    }
}

@Model
final class ChecklistItemRecord {
    var stableID: UUID
    var name: String
    var category: String
    var quantity: Int?
    var note: String
    var isCompleted: Bool
    var isGeneral: Bool
    var destinationIDs: [UUID]
    var sortIndex: Int
    init(item: ChecklistItem, sortIndex: Int) {
        stableID = item.id; name = item.name; category = item.category; quantity = item.quantity
        note = item.note; isCompleted = item.isCompleted; isGeneral = item.isGeneral
        destinationIDs = item.destinationIDs; self.sortIndex = sortIndex
    }
}
