import Foundation

enum TripDateFormatting {
    static func range(start: Date?, end: Date?) -> String {
        switch (start, end) {
        case let (start?, end?):
            "\(start.formatted(.dateTime.day().month(.abbreviated).locale(L10n.locale))) – \(end.formatted(.dateTime.day().month(.abbreviated).year().locale(L10n.locale)))"
        case let (start?, nil):
            L10n.format(
                "From %@",
                String(describing: start.formatted(.dateTime.day().month(.abbreviated).year().locale(L10n.locale))),
            )
        case let (nil, end?):
            L10n.format(
                "Until %@",
                String(describing: end.formatted(.dateTime.day().month(.abbreviated).year().locale(L10n.locale))),
            )
        case (nil, nil):
            L10n.text("Dates not set")
        }
    }
}
