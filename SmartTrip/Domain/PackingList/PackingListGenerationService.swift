import Foundation

@MainActor
protocol PackingListGenerationService {
    func generate(
        for trip: TripPlan,
        language: String,
        activities: [PackingActivity],
        calendar: Calendar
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
        case .invalidContext: "Check the trip's destinations, dates and duration before generating a packing list."
        case .incompleteResponse: "Packing list generation ended before completion. Please try again."
        case .invalidResponse: "The generated packing list couldn't be verified. Please try again."
        case .notConfigured: "AI packing list generation is not configured."
        case .accessDenied: "AI packing list generation is not authorized."
        case .networkUnavailable: "Couldn't connect. Check your internet connection and try again."
        case .timedOut: "Packing list generation timed out. Please try again."
        case .serviceUnavailable: "AI packing list generation is temporarily unavailable."
        case .rateLimited: "Too many generation requests. Please wait before trying again."
        case .refused: "A packing list couldn't be generated for this context."
        }
    }
}
