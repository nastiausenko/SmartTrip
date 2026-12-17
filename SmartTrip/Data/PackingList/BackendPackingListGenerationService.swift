import Foundation
#if DEBUG
    import OSLog
#endif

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
        for trip: TripPlan, scope: PackingListScope, plannedActivities: [UUID: [String]],
        language: String, activities: [PackingActivity] = [], calendar: Calendar = .current,
    ) async throws -> Checklist {
        try Task.checkCancellation()
        let builder = PackingListContextBuilder(calendar: calendar)
        var request = try builder.makeRequest(trip: trip, language: language, activities: activities,
                                              scope: scope, plannedActivities: plannedActivities)
        let scopedTrip = try scope.context(for: trip)
        let weather = try await PackingWeatherCollection().collect(
            destinations: scopedTrip.destinations, service: weatherService, calendar: builder.calendar,
            timeout: weatherTimeout,
        )
        request.weather = weather.isEmpty ? nil : weather
        // Optional weather must not push an otherwise valid trip past the API's body limit.
        if try JSONEncoder().encode(request).count > 32768 {
            request.weather = nil
        }
        guard try JSONEncoder().encode(request).count <= 32768 else {
            throw PackingListGenerationError.invalidContext
        }
        try Task.checkCancellation()
        do {
            let data = try await client.data(
                path: "/api/v1/ai/packing-list", method: .post, body: JSONEncoder().encode(request),
            )
            let response = try decode(data)
            try Task.checkCancellation()
            let refs = Dictionary(uniqueKeysWithValues: scopedTrip.destinations.enumerated().map { (
                "d\($0.offset + 1)",
                $0.element.id,
            ) })
            var draft = try makeDraft(response, refs: refs)
            let existingNames = Set(scope.existingItems(in: trip).map { normalizedChecklistItemName($0.name) })
            draft.items.removeAll { existingNames.contains(normalizedChecklistItemName($0.name)) }
            return draft
        } catch is CancellationError { throw CancellationError() }
        catch let error as BackendHTTPError { throw map(error) }
    }

    private func decode(_ data: Data) throws -> PackingListResponseDTO {
        do { return try JSONDecoder().decode(PackingListResponseDTO.self, from: data) }
        catch {
            let reason = switch error {
            case DecodingError.keyNotFound: "missing_field"
            case DecodingError.typeMismatch: "wrong_type"
            case DecodingError.valueNotFound: "null_required_field"
            case DecodingError.dataCorrupted: "malformed_json"
            default: "unsupported_fields"
            }
            diagnose("ios_decode: " + reason)
            throw PackingListGenerationError.invalidResponse
        }
    }

    private func makeDraft(_ response: PackingListResponseDTO, refs: [String: UUID]) throws -> Checklist {
        guard response.items.count <= 60 else {
            throw invalidDraft("item_count")
        }
        let categories: Set = ["Clothing", "Footwear", "Toiletries", "Health", "Electronics", "Accessories", "Other"]
        var names: Set<String> = []
        let items = try response.items.map { item in
            let key = normalizedChecklistItemName(item.name)
            guard validPackingText(item.name, limit: 100) else {
                throw invalidDraft("name")
            }
            guard categories.contains(item.category) else {
                throw invalidDraft("category")
            }
            guard item.quantity.map({ (1 ... 100).contains($0) }) ?? true else {
                throw invalidDraft("quantity")
            }
            guard item.note
                .map({
                    $0.utf16.count <= 300 && !$0.unicodeScalars
                        .contains(where: CharacterSet.controlCharacters.contains) }) ??
                true
            else {
                throw invalidDraft("note")
            }
            guard names.insert(key).inserted else {
                throw invalidDraft("duplicate_name")
            }
            guard Set(item.destinationRefs).count == item.destinationRefs.count,
                  item.destinationRefs.allSatisfy({ refs[$0] != nil })
            else {
                throw invalidDraft("destination_refs")
            }
            return ChecklistItem(
                name: item.name.trimmingCharacters(in: .whitespacesAndNewlines), category: item.category,
                quantity: item.quantity, note: item.note ?? "", isCompleted: false,
                isGeneral: item.destinationRefs.isEmpty, destinationIDs: item.destinationRefs.compactMap { refs[$0] },
            )
        }
        return Checklist(name: L10n.text("Packing list"), type: .packing, items: items)
    }

    private func invalidDraft(_ reason: String) -> PackingListGenerationError {
        diagnose("ios_validation: " + reason)
        return .invalidResponse
    }

    private func diagnose(_ reason: String) {
        #if DEBUG
            // Only application-owned codes, never response values, context or credentials.
            Logger(subsystem: "SmartTrip", category: "PackingList")
                .warning("Packing list rejected: \(reason, privacy: .public)")
        #endif
    }

    private func map(_ error: BackendHTTPError) -> PackingListGenerationError {
        switch error {
        case .notConfigured, .invalidConfiguration, .invalidPath: return .notConfigured
        case .missingBearerToken: return .accessDenied
        case .timedOut: return .timedOut
        case .network: return .networkUnavailable
        case .invalidResponse:
            diagnose("http_response: invalid_envelope")
            return .invalidResponse
        case .decoding:
            diagnose("ios_decode: invalid_contract")
            return .invalidResponse
        case .encoding: return .invalidContext
        case let .http(status, problem, retryAfter):
            let knownCodes: Set = [
                "llm_not_configured",
                "llm_quota_exceeded",
                "llm_provider_rejected",
                "llm_invalid_response",
                "llm_incomplete_response",
                "llm_refused",
                "llm_unavailable",
                "llm_timeout",
            ]
            let code = problem?.code.flatMap { knownCodes.contains($0) ? $0 : nil } ?? "unknown"
            diagnose("backend_http: \(status) code: \(code)")
            if status == 502 && code == "llm_incomplete_response" {
                return .incompleteResponse
            }
            if status == 502 && code == "llm_provider_rejected" {
                return .serviceUnavailable
            }
            if status == 503 && problem?.code == "llm_not_configured" {
                return .notConfigured
            }
            if status == 429 || problem?.code == "llm_quota_exceeded" {
                return .rateLimited(retryAfter: retryAfter)
            }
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
