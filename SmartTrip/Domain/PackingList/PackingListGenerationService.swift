import Foundation

@MainActor
protocol PackingListGenerationService {
    func generate(
        for trip: TripPlan,
        language: String,
        activities: [PackingActivity],
        calendar: Calendar,
    ) async throws -> Checklist
}

enum PackingActivity: String, CaseIterable {
    case walking, sightseeing, hiking, beach, swimming, business, sports, camping, skiing
}

enum PackingListGenerationError: Error, LocalizedError, Equatable {
    case invalidContext
    case invalidResponse
    case incompleteResponse
    case notConfigured
    case accessDenied
    case networkUnavailable
    case timedOut
    case serviceUnavailable
    case rateLimited(retryAfter: String?)
    case refused

    var errorDescription: String? {
        switch self {
        case .invalidContext: L10n
            .text("Check the trip's destinations, dates and duration before generating a packing list.")
        case .incompleteResponse: L10n.text("Packing list generation ended before completion. Please try again.")
        case .invalidResponse: L10n.text("The generated packing list couldn't be verified. Please try again.")
        case .notConfigured: L10n.text("AI packing list generation is not configured.")
        case .accessDenied: L10n.text("AI packing list generation is not authorized.")
        case .networkUnavailable: L10n.text("Couldn't connect. Check your internet connection and try again.")
        case .timedOut: L10n.text("Packing list generation timed out. Please try again.")
        case .serviceUnavailable: L10n.text("AI packing list generation is temporarily unavailable.")
        case .rateLimited: L10n.text("Too many generation requests. Please wait before trying again.")
        case .refused: L10n.text("A packing list couldn't be generated for this context.")
        }
    }
}
