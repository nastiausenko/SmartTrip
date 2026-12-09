import Foundation

enum TripDateFormatting {
    static func countdown(to start: Date, now: Date, calendar: Calendar = .current) -> String {
        let today = calendar.startOfDay(for: now)
        let target = calendar.startOfDay(for: start)
        let months = calendar.dateComponents([.month], from: today, to: target).month ?? 0
        let days = max(0, calendar.dateComponents([.day], from: today, to: target).day ?? 0)
        guard months > 0 else { return L10n.count("In %lld days", days) }
        let formatter = DateComponentsFormatter()
        var localizedCalendar = calendar
        localizedCalendar.locale = L10n.locale
        formatter.calendar = localizedCalendar
        formatter.allowedUnits = [.month, .day]
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 2
        formatter.zeroFormattingBehavior = .dropAll
        guard let interval = formatter.string(from: today, to: target) else { return L10n.count("In %lld days", days) }
        return L10n.format("In %@", interval)
    }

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
