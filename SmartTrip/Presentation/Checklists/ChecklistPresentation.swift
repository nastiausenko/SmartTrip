import Foundation

enum ChecklistPresentation {
    static func categoryTitle(_ category: String) -> String {
        let standard = ["Clothing", "Footwear", "Toiletries", "Health", "Electronics", "Accessories", "Other", "Documents"]
        guard let key = standard.first(where: { $0.caseInsensitiveCompare(category) == .orderedSame }) else { return category }
        return L10n.text(key)
    }

    static func title(_ checklist: Checklist) -> String {
        let key: String
        let aliases: [String]
        switch checklist.type {
        case .packing: key = "Packing list"; aliases = ["Packing list", "Список речей"]
        case .preparation: key = "Before departure"; aliases = ["Before departure", "Перед від’їздом"]
        case .documents: key = "Documents"; aliases = ["Documents", "Документи"]
        case .custom: return checklist.name
        }
        return aliases.contains(checklist.name) ? L10n.text(key) : checklist.name
    }
}
