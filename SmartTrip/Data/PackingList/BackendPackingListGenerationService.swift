import Foundation

@MainActor
final class BackendPackingListGenerationService: PackingListGenerationService {
    private let client: BackendHTTPClient
    private let weatherService: any WeatherService
    private let weatherTimeout: Duration

    init(client: BackendHTTPClient, weatherService: any WeatherService, weatherTimeout: Duration = .seconds(5)) {
        self.client = client
        self.weatherService = weatherService
        self.weatherTimeout = weatherTimeout
    }

    func generate(
        for trip: TripPlan, language: String, activities: [PackingActivity] = [], calendar: Calendar = .current
    ) async throws -> Checklist {
        try Task.checkCancellation()
        let builder = PackingListContextBuilder(calendar: calendar)
        var request = try builder.makeRequest(trip: trip, language: language, activities: activities)
        let weather = try await PackingWeatherCollection().collect(
            destinations: trip.destinations, service: weatherService, calendar: builder.calendar, timeout: weatherTimeout
        )
        request.weather = weather.isEmpty ? nil : weather
        // Optional weather must not push an otherwise valid trip past the API's body limit.
        if try JSONEncoder().encode(request).count > 32768 { request.weather = nil }
        guard try JSONEncoder().encode(request).count <= 32768 else { throw PackingListGenerationError.invalidContext }
        try Task.checkCancellation()
        do {
            let response = try await client.json(
                PackingListResponseDTO.self, path: "/api/v1/ai/packing-list", method: .post, body: request
            )
            try Task.checkCancellation()
            let refs = Dictionary(uniqueKeysWithValues: trip.destinations.enumerated().map { ("d\($0.offset + 1)", $0.element.id) })
            return try makeDraft(response, refs: refs)
        } catch is CancellationError { throw CancellationError() }
        catch let error as BackendHTTPError { throw map(error) }
    }

    private func makeDraft(_ response: PackingListResponseDTO, refs: [String: UUID]) throws -> Checklist {
        guard (1...60).contains(response.items.count) else { throw PackingListGenerationError.invalidResponse }
        let categories: Set<String> = ["Clothing", "Footwear", "Toiletries", "Health", "Documents", "Electronics", "Accessories", "Other"]
        var names: Set<String> = []
        let items = try response.items.map { item in
            let key = String(String.UnicodeScalarView(item.name.precomposedStringWithCompatibilityMapping.unicodeScalars.filter {
                CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
            })).uppercased()
            guard validPackingText(item.name, limit: 100), categories.contains(item.category),
                  item.quantity.map({ (1...100).contains($0) }) ?? true,
                  item.note.map({ $0.utf16.count <= 300 && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }) ?? true,
                  names.insert(key).inserted,
                  Set(item.destinationRefs).count == item.destinationRefs.count,
                  item.destinationRefs.allSatisfy({ refs[$0] != nil }) else { throw PackingListGenerationError.invalidResponse }
            return ChecklistItem(
                name: item.name.trimmingCharacters(in: .whitespacesAndNewlines), category: item.category,
                quantity: item.quantity, note: item.note ?? "", isCompleted: false,
                isGeneral: item.destinationRefs.isEmpty, destinationIDs: item.destinationRefs.compactMap { refs[$0] }
            )
        }
        return Checklist(name: String(localized: "Packing list"), type: .packing, items: items)
    }

    private func map(_ error: BackendHTTPError) -> PackingListGenerationError {
        switch error {
        case .notConfigured, .invalidConfiguration, .invalidPath: return .notConfigured
        case .missingBearerToken: return .accessDenied
        case .timedOut: return .timedOut
        case .network: return .networkUnavailable
        case .invalidResponse, .decoding: return .invalidResponse
        case .encoding: return .invalidContext
        case let .http(status, problem, retryAfter):
            if status == 503 && problem?.code == "llm_not_configured" { return .notConfigured }
            if status == 429 || problem?.code == "llm_quota_exceeded" { return .rateLimited(retryAfter: retryAfter) }
            switch status {
            case 400, 413: return .invalidContext
            case 401, 403: return .accessDenied
            case 422: return .refused
            case 504: return .timedOut
            case 502: return .invalidResponse
            default: return .serviceUnavailable
            }
        }
    }
}
