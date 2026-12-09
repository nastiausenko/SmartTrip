import Foundation

struct ItineraryRequestDTO: Encodable {
    let schemaVersion = 1
    let language: String
    let scope: String
    let selectedDate: String?
    struct Destination: Encodable {
        let ref: String; let name: String; let country: String?; let arrivalDate: String; let departureDate: String; let timeZoneID: String
    }

    struct Place: Encodable {
        let ref: String; let name: String; let coordinate: GeographicCoordinate?; let category: String?; let priority: String?; var isRecommendation: Bool =
            false
    }

    struct Activity: Encodable {
        let ref: String; let placeRef: String?; let title: String; let order: Int; let startMinute: Int?; let durationMinutes: Int?
    }

    struct Day: Encodable { let date: String; let activities: [Activity] }
    struct Accommodation: Encodable { let coordinate: GeographicCoordinate }
    struct Weather: Encodable {
        let date: String; let source: String; let isComplete: Bool
        let minTemperatureCelsius: Double?; let maxTemperatureCelsius: Double?; let conditionCode: Int?
        let precipitationProbabilityPercent: Double?; let historicalRainFrequency: Double?
    }

    let destination: Destination
    let options: ItineraryGenerationOptions
    var placeSelection: String = "myPlaces"
    let places: [Place]
    let existingDays: [Day]
    let accommodation: Accommodation?
    var weather: [Weather]?
    enum CodingKeys: String,
        CodingKey
    { case schemaVersion, language, placeSelection, scope, selectedDate, destination, options, places,
           existingDays, accommodation, weather
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(placeSelection, forKey: .placeSelection)
        try c.encode(schemaVersion, forKey: .schemaVersion); try c.encode(language, forKey: .language); try c.encode(
            scope,
            forKey: .scope,
        )
        // Entire stay requires explicit null; synthesized Optional encoding omits the key.
        try c.encode(selectedDate, forKey: .selectedDate)
        try c.encode(destination, forKey: .destination); try c.encode(options, forKey: .options); try c.encode(
            places,
            forKey: .places,
        )
        try c.encode(existingDays, forKey: .existingDays); try c.encode(accommodation, forKey: .accommodation); try c
            .encode(
                weather,
                forKey: .weather,
            )
    }
}

struct ItineraryResponseDTO: Decodable {
    struct Activity: Decodable {
        let activityRef: String?; let placeRef: String?; let order: Int; let recommendedStartMinute: Int?; let recommendedDurationMinutes: Int?
    }

    struct Day: Decodable { let date: String; let activities: [Activity] }
    struct Warning: Decodable { let code: String; let date: String?; let activityRef: String? }
    let days: [Day]
    let omittedActivityRefs: [String]
    let warnings: [Warning]
    static func decode(_ data: Data) throws -> Self {
        /// Check closed objects and required nullable fields before Codable's permissive decoding.
        func object(_ value: Any, keys: Set<String>) throws -> [String: Any] {
            guard let object = value as? [String: Any],
                  Set(object.keys) == keys
            else {
                throw ItineraryGenerationError.invalidResponse
            }
            return object
        }
        let root = try object(
            JSONSerialization.jsonObject(with: data),
            keys: ["days", "omittedActivityRefs", "warnings"],
        )
        guard let days = root["days"] as? [Any],
              let warnings = root["warnings"] as? [Any]
        else {
            throw ItineraryGenerationError.invalidResponse
        }
        for raw in days {
            let day = try object(raw, keys: ["date", "activities"])
            guard let activities = day["activities"] as? [Any] else {
                throw ItineraryGenerationError.invalidResponse
            }
            for activity in activities {
                _ = try object(
                    activity,
                    keys: ["activityRef", "placeRef", "order", "recommendedStartMinute", "recommendedDurationMinutes"],
                )
            }
        }
        for warning in warnings {
            _ = try object(warning, keys: ["code", "date", "activityRef"])
        }
        return try JSONDecoder().decode(Self.self, from: data)
    }
}
