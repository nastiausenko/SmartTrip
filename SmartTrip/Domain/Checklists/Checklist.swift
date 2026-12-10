import Foundation

enum ChecklistType: String, Codable, CaseIterable, Identifiable {
    case packing, preparation, documents, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .packing: L10n.text("Packing"); case .preparation: L10n.text("Preparation"); case .documents: L10n
            .text("Documents"); case .custom: L10n.text("Custom")
        }
    }

    var icon: String {
        switch self {
        case .packing: "suitcase.rolling"; case .preparation: "checklist"; case .documents: "doc.text"; case .custom: "list.bullet.rectangle"
        }
    }
}

struct Checklist: Identifiable, Hashable {
    var id = UUID()
    var name: String
    var description: String = ""
    var type: ChecklistType = .custom
    var items: [ChecklistItem] = []

    static func defaultsForNewTrip() -> [Checklist] {
        [
            Checklist(name: L10n.text("Packing list"), type: .packing),
            Checklist(name: L10n.text("Before departure"), type: .preparation),
            Checklist(
                name: L10n.text("Documents"),
                type: .documents,
                items: [
                    L10n.text("ID card"),
                    L10n.text("Passport"),
                    L10n.text("Tickets"),
                    L10n.text("Booking confirmations"),
                    L10n.text("Travel insurance"),
                ].map { ChecklistItem(name: $0, category: L10n.text("Documents")) },
            ),
        ]
    }

    func validate(destinationIDs: Set<UUID>) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChecklistError.invalidName
        }
        guard Set(items.map(\.id)).count == items.count else {
            throw ChecklistError.duplicateItems
        }
        for item in items {
            guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  item.quantity.map({ $0 > 0 }) ?? true
            else {
                throw ChecklistError.invalidItem
            }
            guard Set(item.destinationIDs).isSubset(of: destinationIDs),
                  !item.isGeneral || item.destinationIDs.isEmpty
            else {
                throw ChecklistError.invalidScope
            }
        }
    }
}

struct ChecklistItem: Identifiable, Hashable {
    var id = UUID()
    var name: String
    var category: String = L10n.text("Other")
    var quantity: Int?
    var note: String = ""
    var isCompleted = false
    var isGeneral = true
    var destinationIDs: [UUID] = []
}

enum ChecklistFilter: Hashable, Identifiable {
    case all, general, destination(UUID)
    var id: Self { self }
    func includes(_ item: ChecklistItem) -> Bool {
        switch self {
        case .all: true
        case .general: item.isGeneral
        case let .destination(id): !item.isGeneral && item.destinationIDs.contains(id)
        }
    }
}

enum ChecklistError: LocalizedError {
    case invalidName, invalidItem, invalidScope, duplicateItems, notFound, packingTypeLocked
    var errorDescription: String? {
        switch self {
        case .invalidName: L10n.text("Enter a checklist name.")
        case .invalidItem: L10n.text("Enter an item name, category and a quantity greater than zero.")
        case .invalidScope: L10n.text("Choose destinations belonging to this trip.")
        case .duplicateItems: L10n.text("The checklist contains duplicate item identifiers.")
        case .notFound: L10n.text("This checklist no longer exists.")
        case .packingTypeLocked: L10n.text("The packing list type cannot be changed.")
        }
    }
}
