import Foundation

struct PackingListAdditionResult: Identifiable, Hashable {
    let checklistID: UUID
    let addedCount: Int
    let skippedCount: Int
    var id: UUID { checklistID }
}

enum PackingListAdditionError: Error, LocalizedError {
    case packingListMissing
    case invalidDestinations(Set<UUID>)

    var errorDescription: String? {
        switch self {
        case .packingListMissing: L10n.text("Create a packing list to add these items.")
        case .invalidDestinations: L10n
            .text("Some destinations have changed. Fix the highlighted items or deselect them.")
        }
    }
}

func normalizedChecklistItemName(_ name: String) -> String {
    String(String.UnicodeScalarView(name.precomposedStringWithCompatibilityMapping.unicodeScalars.filter {
        CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
    })).uppercased()
}

struct PackingListAdditionPlan {
    let items: [ChecklistItem]
    let skippedCount: Int

    init(items: [ChecklistItem], existingNames: [String], destinationIDs: Set<UUID>) throws {
        guard !items.isEmpty else {
            throw ChecklistError.invalidItem
        }
        let invalidIDs = Set(items.filter { item in
            item.isGeneral ? !item.destinationIDs.isEmpty :
                item.destinationIDs.isEmpty || !Set(item.destinationIDs).isSubset(of: destinationIDs) ||
                Set(item.destinationIDs).count != item.destinationIDs.count
        }.map(\.id))
        guard invalidIDs.isEmpty else {
            throw PackingListAdditionError.invalidDestinations(invalidIDs)
        }
        try Checklist(name: L10n.text("Packing list"), type: .packing, items: items)
            .validate(destinationIDs: destinationIDs)
        var names = Set(existingNames.map(normalizedChecklistItemName))
        var additions: [ChecklistItem] = []
        for item in items where names.insert(normalizedChecklistItemName(item.name)).inserted {
            additions.append(ChecklistItem(
                name: item.name,
                category: item.category,
                quantity: item.quantity,
                note: item.note,
                isCompleted: false,
                isGeneral: item.isGeneral,
                destinationIDs: item.destinationIDs,
            ))
        }
        self.items = additions
        skippedCount = items.count - additions.count
    }
}
