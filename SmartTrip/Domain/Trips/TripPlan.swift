import Foundation

struct TripPlan: Identifiable, Hashable {
    let id: UUID
    var name: String
    var tripDescription: String?
    var destinations: [DestinationPlan]
    var startDate: Date?
    var endDate: Date?
    var travelersCount: Int
    var coverAssetName: String?
    var coverPhotoData: Data?
    var budgetAmount: Double?
    var budgetCurrencyCode: String?

    init(
        id: UUID = UUID(),
        name: String,
        tripDescription: String? = nil,
        destinations: [DestinationPlan] = [],
        startDate: Date? = nil,
        endDate: Date? = nil,
        travelersCount: Int = 1,
        coverAssetName: String? = nil,
        coverPhotoData: Data? = nil,
        budgetAmount: Double? = nil,
        budgetCurrencyCode: String? = nil
    ) {
        self.id = id
        self.name = name
        self.tripDescription = tripDescription
        self.destinations = destinations
        self.startDate = startDate
        self.endDate = endDate
        self.travelersCount = travelersCount
        self.coverAssetName = coverAssetName
        self.coverPhotoData = coverPhotoData
        self.budgetAmount = budgetAmount
        self.budgetCurrencyCode = budgetCurrencyCode
    }

    func validate(calendar: Calendar = .current) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TripValidationError.emptyName
        }
        guard travelersCount > 0 else { throw TripValidationError.invalidTravelersCount }
        let schedule = TripSchedule(calendar: calendar)
        guard schedule.isValid(startDate: startDate, endDate: endDate) else {
            throw TripValidationError.invalidDates
        }
        guard Set(destinations.map(\.id)).count == destinations.count else {
            throw TripValidationError.duplicateDestinations
        }
        for destination in destinations {
            guard !destination.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TripValidationError.emptyDestinationName
            }
            guard schedule.isValid(startDate: destination.arrivalDate, endDate: destination.departureDate) else {
                throw TripValidationError.invalidDates
            }
            if let coordinate = destination.coordinate, !coordinate.isValid {
                throw TripValidationError.invalidCoordinate
            }
        }
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

enum TripValidationError: LocalizedError, Equatable {
    case emptyName, invalidTravelersCount, invalidDates, duplicateDestinations
    case emptyDestinationName, invalidCoordinate

    var errorDescription: String? {
        switch self {
        case .emptyName: "Enter a trip name."
        case .invalidTravelersCount: "A trip needs at least one traveler."
        case .invalidDates: "The end date cannot be earlier than the start date."
        case .duplicateDestinations: "The same stop cannot appear twice in the route."
        case .emptyDestinationName: "Enter a destination name."
        case .invalidCoordinate: "The destination coordinates are invalid."
        }
    }
}
