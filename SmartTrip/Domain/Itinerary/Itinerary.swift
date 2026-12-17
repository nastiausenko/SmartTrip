import Foundation

struct ItineraryItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var savedPlaceID: UUID?
    var title: String
    var startMinute: Int?
    var durationMinutes: Int?
    var sortIndex = 0
    var placeCoordinate: GeographicCoordinate?
    var placeCategory: PlaceCategory?
    var providerPlaceID: String?
    var isAISuggested: Bool?
    func referencesSamePlace(as other: ItineraryItem) -> Bool {
        if let savedPlaceID, savedPlaceID == other.savedPlaceID {
            return true
        }
        if let providerPlaceID, providerPlaceID == other.providerPlaceID {
            return true
        }
        guard let left = placeCoordinate, let right = other.placeCoordinate else {
            return false
        }
        return title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == other.title
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: .current,
            )
            && abs(left.latitude - right.latitude) < 0.0002 && abs(left.longitude - right.longitude) < 0.0002
    }

    func validate() throws {
        guard placeCoordinate?.isValid != false, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              startMinute.map({ (0 ..< 1440).contains($0) }) ?? true,
              durationMinutes.map({ (1 ... 1440).contains($0) }) ?? true
        else {
            throw ItineraryError.invalid
        }
        if let startMinute, let durationMinutes, startMinute + durationMinutes > 1440 {
            throw ItineraryError.invalid
        }
    }
}

struct ItineraryDay: Codable, Equatable {
    let destinationID: UUID
    let date: String
    let timeZoneID: String
    var notes = ""
    var items: [ItineraryItem] = []
    var isEmpty: Bool { items.isEmpty && notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

enum ItineraryError: LocalizedError {
    case invalid, outOfRange, referencedData
    var errorDescription: String? {
        switch self {
        case .invalid: L10n.text("Check itinerary ownership, dates, time zone and activities.")
        case .outOfRange: L10n.text("The day is outside the destination dates. Existing plans are preserved.")
        case .referencedData: L10n
            .text("Remove or convert the related itinerary activities and notes before deleting this data.")
        }
    }
}

struct ItineraryCalendar {
    let timeZoneID: String
    private var formatter: DateFormatter {
        let value = DateFormatter(); value.calendar = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "en_US_POSIX"); value.timeZone = TimeZone(identifier: timeZoneID)
        value.dateFormat = "yyyy-MM-dd"; value.isLenient = false
        return value
    }

    func day(_ date: Date) -> String { formatter.string(from: date) }
    func validate(_ date: String) throws {
        guard TimeZone(identifier: timeZoneID) != nil, let parsed = formatter.date(from: date),
              day(parsed) == date
        else {
            throw ItineraryError.invalid
        }
    }

    func contains(_ date: String, destination: DestinationPlan) throws -> Bool {
        try validate(date)
        if let arrival = destination.arrivalDate, date < day(arrival) {
            return false
        }
        if let departure = destination.departureDate, date > day(departure) {
            return false
        }
        return true
    }

    func dates(for destination: DestinationPlan) throws -> [String] {
        guard let zone = TimeZone(identifier: timeZoneID) else {
            throw ItineraryError.invalid
        }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        try TripSchedule(calendar: calendar).validate(destination: destination)
        guard let start = destination.arrivalDate, let end = destination.departureDate else {
            return []
        }
        var cursor = calendar.startOfDay(for: start)
        var result: [String] = []
        while cursor <= calendar.startOfDay(for: end) {
            result.append(day(cursor))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor),
                  next > cursor
            else {
                throw ItineraryError.invalid
            }
            cursor = next
        }
        return result
    }
}

@MainActor protocol ItineraryRepository {
    func itineraryGenerationInput(tripID: UUID, destinationID: UUID, timeZoneID: String) throws
        -> ItineraryGenerationInput
    func validateItineraryProposal(_ proposal: ItineraryProposal) throws
    func applyItineraryProposal(_ proposal: ItineraryProposal) throws
    func itineraryDays(tripID: UUID, destinationID: UUID) throws -> [ItineraryDay]
    func saveItineraryDay(_ day: ItineraryDay, tripID: UUID) throws
    func moveItineraryItem(id: UUID, from: ItineraryDay, to: ItineraryDay, index: Int, tripID: UUID) throws
}

extension ItineraryRepository {
    func addItineraryItems(_ items: [ItineraryItem], day: ItineraryDay, tripID: UUID) throws {
        var current = try itineraryDays(tripID: tripID, destinationID: day.destinationID)
            .first { $0.date == day.date } ?? ItineraryDay(
                destinationID: day.destinationID,
                date: day.date,
                timeZoneID: day.timeZoneID,
            )
        for var item in items {
            try item.validate()
            guard !current.items.contains(where: { $0.referencesSamePlace(as: item) }) else {
                continue
            }
            item.sortIndex = current.items.count
            current.items.append(item)
        }
        try saveItineraryDay(current, tripID: tripID)
    }

    func saveItineraryItem(_ item: ItineraryItem, day: ItineraryDay, tripID: UUID) throws {
        var current = try itineraryDays(tripID: tripID, destinationID: day.destinationID)
            .first { $0.date == day.date } ?? ItineraryDay(
                destinationID: day.destinationID,
                date: day.date,
                timeZoneID: day.timeZoneID,
            )
        current.items.removeAll { $0.id == item.id }
        current.items.insert(item, at: min(max(item.sortIndex, 0), current.items.count))
        try saveItineraryDay(current, tripID: tripID)
    }

    func deleteItineraryItem(id: UUID, day: ItineraryDay, tripID: UUID) throws {
        guard var current = try itineraryDays(tripID: tripID, destinationID: day.destinationID)
            .first(where: { $0.date == day.date }),
            current.items.contains(where: { $0.id == id })
        else {
            throw ItineraryError.invalid
        }
        current.items.removeAll { $0.id == id }; try saveItineraryDay(current, tripID: tripID)
    }

    func saveItineraryNotes(_ notes: String, day: ItineraryDay, tripID: UUID) throws {
        var current = try itineraryDays(tripID: tripID, destinationID: day.destinationID)
            .first { $0.date == day.date } ?? ItineraryDay(
                destinationID: day.destinationID,
                date: day.date,
                timeZoneID: day.timeZoneID,
            )
        current.notes = notes; try saveItineraryDay(current, tripID: tripID)
    }
}
