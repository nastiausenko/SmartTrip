import Foundation

enum ChecklistType: String, Codable, CaseIterable, Identifiable {
    case packing, preparation, documents, custom
    var id: String { rawValue }
    var title: String {
        switch self { case .packing: "Packing"; case .preparation: "Preparation"; case .documents: "Documents"; case .custom: "Custom" }
    }
    var icon: String {
        switch self { case .packing: "suitcase.rolling"; case .preparation: "checklist"; case .documents: "doc.text"; case .custom: "list.bullet.rectangle" }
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
            Checklist(name: "Packing list", type: .packing),
            Checklist(name: "Before departure", type: .preparation),
            Checklist(name: "Documents", type: .documents, items: ["ID card", "Passport", "Tickets", "Booking confirmations", "Travel insurance"].map { ChecklistItem(name: $0, category: "Documents") })
        ]
    }

    func validate(destinationIDs: Set<UUID>) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ChecklistError.invalidName }
        guard Set(items.map(\.id)).count == items.count else { throw ChecklistError.duplicateItems }
        for item in items {
            guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  item.quantity.map({ $0 > 0 }) ?? true else { throw ChecklistError.invalidItem }
            guard Set(item.destinationIDs).isSubset(of: destinationIDs),
                  !item.isGeneral || item.destinationIDs.isEmpty else { throw ChecklistError.invalidScope }
        }
    }
}

struct ChecklistItem: Identifiable, Hashable {
    var id = UUID()
    var name: String
    var category: String = "Other"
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
        case .destination(let id): !item.isGeneral && item.destinationIDs.contains(id)
        }
    }
}

enum ChecklistError: LocalizedError {
    case invalidName, invalidItem, invalidScope, duplicateItems, notFound
    var errorDescription: String? {
        switch self {
        case .invalidName: "Enter a checklist name."
        case .invalidItem: "Enter an item name, category and a quantity greater than zero."
        case .invalidScope: "Choose destinations belonging to this trip."
        case .duplicateItems: "The checklist contains duplicate item identifiers."
        case .notFound: "This checklist no longer exists."
        }
    }
}
