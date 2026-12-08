import Foundation

@MainActor final class BackendItineraryGenerationService: ItineraryGenerationService {
    private let client: BackendHTTPClient
    private let repository: any ItineraryRepository
    private let weatherService: any WeatherService
    private let isGuest: Bool
    init(client: BackendHTTPClient, repository: any ItineraryRepository, weatherService: any WeatherService, isGuest: Bool = false) {
        self.client = client; self.repository = repository; self.weatherService = weatherService; self.isGuest = isGuest
    }
    func generate(tripID: UUID, destinationID: UUID, timeZoneID: String, settings: ItineraryGenerationSettings) async throws -> ItineraryProposal {
        try Task.checkCancellation()
        guard !isGuest else { throw ItineraryGenerationError.accessDenied }
        let input = try repository.itineraryGenerationInput(tripID: tripID, destinationID: destinationID, timeZoneID: timeZoneID)
        var context = try ItineraryContextBuilder().prepare(input, settings: settings)
        if settings.options.weatherConditions {
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: timeZoneID) ?? .current
            do {
                let weather = try await weatherService.weather(for: input.destination, calendar: calendar)
                guard weather.timezone == timeZoneID else { throw WeatherError.invalidResponse }
                context.request.weather = weather.days.filter { context.targetDates.contains($0.date) }.compactMap { day in
                    let min = day.values[.minimumTemperature]?.value, max = day.values[.maximumTemperature]?.value
                    let condition = day.values[.condition]?.value
                    let probability = day.values[.precipitationProbability]?.value
                    let rain = day.historicalRainFrequency
                    guard [min, max].compactMap({ $0 }).allSatisfy({ $0.isFinite && (-100...70).contains($0) }), !(min != nil && max != nil && (min ?? 0) > (max ?? 0)),
                          probability.map({ $0.isFinite && (0...100).contains($0) }) ?? true,
                          rain.map({ $0.isFinite && (0...1).contains($0) }) ?? true,
                          condition.map({ $0.isFinite && (0...99).contains($0) && $0.rounded() == $0 }) ?? true else { return nil }
                    return .init(date: day.date, source: day.source.rawValue, isComplete: day.isComplete, minTemperatureCelsius: min, maxTemperatureCelsius: max, conditionCode: condition.map(Int.init), precipitationProbabilityPercent: day.source == .forecast ? probability : nil, historicalRainFrequency: day.source == .forecast ? nil : rain)
                }
            } catch is CancellationError { throw CancellationError() }
            catch { context.request.weather = nil }
        }
        try Task.checkCancellation()
        let body = try JSONEncoder().encode(context.request)
        guard body.count <= 32768 else { throw ItineraryGenerationError.invalidContext }
        let data = try await client.data(path: "/api/v1/ai/itinerary", method: .post, body: body)
        try Task.checkCancellation()
        let current = try repository.itineraryGenerationInput(tripID: tripID, destinationID: destinationID, timeZoneID: timeZoneID)
        guard try ItineraryContextBuilder().prepare(current, settings: settings).fingerprint == context.fingerprint else { throw ItineraryGenerationError.staleProposal }
        return try ItineraryProposalValidator().proposal(data: data, context: context)
    }
}
