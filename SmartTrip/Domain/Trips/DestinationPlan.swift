import Foundation

struct DestinationPlan: Identifiable, Hashable {
    let id: UUID
    var name: String
    var country: String?
    var arrivalDate: Date?
    var departureDate: Date?
    var coverAssetName: String?
    var coordinate: GeographicCoordinate?

    init(
        id: UUID = UUID(),
        name: String,
        country: String? = nil,
        arrivalDate: Date? = nil,
        departureDate: Date? = nil,
        coverAssetName: String? = nil,
        coordinate: GeographicCoordinate? = nil
    ) {
        self.id = id
        self.name = name
        self.country = country
        self.arrivalDate = arrivalDate
        self.departureDate = departureDate
        self.coverAssetName = coverAssetName
        self.coordinate = coordinate
    }

    func validate(calendar: Calendar = .current) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TripValidationError.emptyDestinationName
        }
        guard TripSchedule(calendar: calendar).isValid(startDate: arrivalDate, endDate: departureDate) else {
            throw TripValidationError.invalidDates
        }
        if let coordinate, !coordinate.isValid { throw TripValidationError.invalidCoordinate }
    }
}

struct GeographicCoordinate: Hashable {
    let latitude: Double
    let longitude: Double

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}
