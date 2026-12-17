import Foundation

struct PackingListRequestDTO: Encodable {
    let language: String
    let durationDays: Int?
    let destinations: [PackingDestinationDTO]
    var weather: [PackingWeatherDTO]?
    let activities: [String]?
    let scope: String
    let existingItems: [PackingExistingItemDTO]
}

struct PackingExistingItemDTO: Encodable {
    let name: String
    let category: String
    let quantity: Int?
    let isCompleted: Bool
    let destinationRefs: [String]
}

struct PackingDestinationDTO: Encodable {
    let ref: String
    let city: String
    let country: String
    let arrivalDate: String?
    let departureDate: String?
    var plannedActivities: [String]? = nil
}

struct PackingWeatherDTO: Encodable {
    let destinationRef: String
    let source: String
    let coveredDays: Int
    let totalDays: Int
    let minTemperatureCelsius: Double?
    let maxTemperatureCelsius: Double?
    let precipitationMillimeters: Double?
    let precipitationProbabilityPercent: Double?
    let historicalRainFrequency: Double?
    let maxWindSpeedKmh: Double?
    let maxUvIndex: Double?
}

struct PackingListResponseDTO: Decodable {
    let items: [PackingItemDTO]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: PackingResponseKey.self)
        guard Set(container.allKeys.map(\.stringValue)) == ["items"] else {
            throw PackingListGenerationError.invalidResponse
        }
        items = try container.decode([PackingItemDTO].self, forKey: PackingResponseKey("items"))
    }
}

struct PackingItemDTO: Decodable {
    let name: String
    let category: String
    let quantity: Int?
    let note: String?
    let destinationRefs: [String]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: PackingResponseKey.self)
        let allowed: Set = ["name", "category", "quantity", "note", "destinationRefs"]
        guard Set(container.allKeys.map(\.stringValue)).isSubset(of: allowed) else {
            throw PackingListGenerationError.invalidResponse
        }
        name = try container.decode(String.self, forKey: PackingResponseKey("name"))
        category = try container.decode(String.self, forKey: PackingResponseKey("category"))
        quantity = try container.decodeIfPresent(Int.self, forKey: PackingResponseKey("quantity"))
        note = try container.decodeIfPresent(String.self, forKey: PackingResponseKey("note"))
        destinationRefs = try container.decode([String].self, forKey: PackingResponseKey("destinationRefs"))
    }
}

private struct PackingResponseKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil
    init(_ value: String) { stringValue = value }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue _: Int) { nil }
}
