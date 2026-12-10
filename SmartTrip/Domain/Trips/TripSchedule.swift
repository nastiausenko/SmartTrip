import Foundation

enum TripStatus {
    case planning, upcoming, inProgress, completed
}

struct TripSchedule {
    var calendar: Calendar = .current

    struct Conflict: Error, LocalizedError, Equatable {
        let destinationIDs: Set<UUID>
        let message: String
        var errorDescription: String? { message }
    }

    enum Field {
        case tripStart, tripEnd, arrival(UUID), departure(UUID)
    }

    struct DateLimits {
        let earliest: Date?
        let latest: Date?
    }

    func earliestEditableDate(original: Date?, now: Date = Date()) -> Date {
        let today = calendar.startOfDay(for: now)
        return min(today, original.map(calendar.startOfDay) ?? today)
    }

    func validateEditedDate(_ date: Date?, original: Date?, now: Date = Date()) throws {
        guard let date, original.map({ calendar.isDate($0, inSameDayAs: date) }) != true else {
            return
        }
        guard calendar.startOfDay(for: date) >= calendar.startOfDay(for: now) else {
            throw Conflict(destinationIDs: [], message: L10n.text("Dates cannot be before today."))
        }
    }

    func isValid(startDate: Date?, endDate: Date?) -> Bool {
        guard let startDate, let endDate else {
            return true
        }
        return calendar.startOfDay(for: startDate) <= calendar.startOfDay(for: endDate)
    }

    func conflicts(in trip: TripPlan) -> [Conflict] {
        var result: [Conflict] = []
        let start = trip.startDate.map(calendar.startOfDay)
        let end = trip.endDate.map(calendar.startOfDay)
        if !isValid(startDate: start, endDate: end) {
            result.append(Conflict(
                destinationIDs: [],
                message: L10n.text("The trip end date cannot be before its start date."),
            ))
        }
        var previous: (date: Date, name: String, id: UUID, label: String)?
        for destination in trip.destinations {
            for (label, value) in [
                (L10n.text("arrival"), destination.arrivalDate),
                (L10n.text("departure"), destination.departureDate),
            ] {
                guard let value else {
                    continue
                }
                let day = calendar.startOfDay(for: value)
                if let start, day < start {
                    result.append(Conflict(
                        destinationIDs: [destination.id],
                        message: L10n.format(
                            "%@: %@ %@ is before the trip start %@.",
                            String(describing: destination.name),
                            String(describing: label),
                            String(describing: formatted(day)),
                            String(describing: formatted(start)),
                        ),
                    ))
                }
                if let end, day > end {
                    result.append(Conflict(
                        destinationIDs: [destination.id],
                        message: L10n.format(
                            "%@: %@ %@ is after the trip end %@.",
                            String(describing: destination.name),
                            String(describing: label),
                            String(describing: formatted(day)),
                            String(describing: formatted(end)),
                        ),
                    ))
                }
                if let previous, day < previous.date {
                    let message = previous.id == destination.id
                        ? L10n.format(
                            "%@: departure cannot be before arrival %@.",
                            String(describing: destination.name),
                            String(describing: formatted(previous.date)),
                        )
                        : L10n.format(
                            "%@: %@ %@ is before %@'s %@ on %@. Stays may share only the transfer day.",
                            String(describing: destination.name),
                            String(describing: label),
                            String(describing: formatted(day)),
                            String(describing: previous.name),
                            String(describing: previous.label),
                            String(describing: formatted(previous.date)),
                        )
                    result.append(Conflict(destinationIDs: [previous.id, destination.id], message: message))
                }
                if previous == nil || day >= (previous?.date ?? day) {
                    previous = (day, destination.name, destination.id, label)
                }
            }
        }
        return result
    }

    func validate(_ trip: TripPlan) throws {
        if let conflict = conflicts(in: trip).first {
            throw conflict
        }
    }

    func validate(destination: DestinationPlan) throws {
        try validate(TripPlan(name: "", destinations: [destination]))
    }

    /// This is a derived available period, never a mutation of the user's optional dates.
    func availableRange(for trip: TripPlan) -> (start: Date?, end: Date?) {
        let known = trip.destinations.flatMap { [$0.arrivalDate, $0.departureDate].compactMap(\.self) }
            .map(calendar.startOfDay)
        return (
            trip.startDate.map(calendar.startOfDay) ?? known.min(),
            trip.endDate.map(calendar.startOfDay) ?? known.max(),
        )
    }

    func days(for trip: TripPlan) -> Int? {
        guard conflicts(in: trip).isEmpty else {
            return nil
        }
        let range = availableRange(for: trip)
        return days(startDate: range.start, endDate: range.end)
    }

    func nights(for trip: TripPlan) -> Int? { days(for: trip).map { $0 - 1 } }

    func limits(for field: Field, in trip: TripPlan) -> DateLimits {
        let known = trip.destinations.flatMap { [$0.arrivalDate, $0.departureDate].compactMap(\.self) }
        switch field {
        case .tripStart:
            return DateLimits(
                earliest: nil,
                latest: ([trip.endDate].compactMap(\.self) + known).map(calendar.startOfDay).min(),
            )
        case .tripEnd:
            return DateLimits(
                earliest: ([trip.startDate].compactMap(\.self) + known).map(calendar.startOfDay).max(),
                latest: nil,
            )
        case let .arrival(id), let .departure(id):
            guard let index = trip.destinations.firstIndex(where: { $0.id == id }) else {
                return DateLimits(
                    earliest: trip.startDate,
                    latest: trip.endDate,
                )
            }
            let destination = trip.destinations[index]
            var lower = [trip.startDate].compactMap(\.self)
            var upper = [trip.endDate].compactMap(\.self)
            lower += trip.destinations.prefix(index).flatMap { [$0.arrivalDate, $0.departureDate].compactMap(\.self) }
            upper += trip.destinations.dropFirst(index + 1)
                .flatMap { [$0.arrivalDate, $0.departureDate].compactMap(\.self) }
            if case .arrival = field {
                upper += [destination.departureDate].compactMap(\.self)
            } else {
                lower += [destination.arrivalDate].compactMap(\.self)
            }
            return DateLimits(
                earliest: lower.map(calendar.startOfDay).max(),
                latest: upper.map(calendar.startOfDay).min(),
            )
        }
    }

    func status(for trip: TripPlan, now: Date) -> TripStatus {
        let range = availableRange(for: trip)
        guard let start = range.start, let end = range.end, conflicts(in: trip).isEmpty else {
            return .planning
        }
        let today = calendar.startOfDay(for: now)
        if today < start {
            return .upcoming
        }
        if today > end {
            return .completed
        }
        return .inProgress
    }

    func nights(startDate: Date?, endDate: Date?) -> Int? {
        guard let startDate, let endDate, isValid(startDate: startDate, endDate: endDate) else {
            return nil
        }
        return calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: startDate),
            to: calendar.startOfDay(for: endDate),
        ).day
    }

    func days(startDate: Date?, endDate: Date?) -> Int? { nights(startDate: startDate, endDate: endDate).map { $0 + 1 }
    }

    func daysUntilStart(of trip: TripPlan, now: Date) -> Int? {
        guard let start = availableRange(for: trip).start, conflicts(in: trip).isEmpty else {
            return nil
        }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: start).day
    }

    func currentDay(of trip: TripPlan, now: Date) -> Int? {
        guard status(for: trip, now: now) == .inProgress,
              let offset = nights(startDate: availableRange(for: trip).start, endDate: now)
        else {
            return nil
        }
        return offset + 1
    }

    private func formatted(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
