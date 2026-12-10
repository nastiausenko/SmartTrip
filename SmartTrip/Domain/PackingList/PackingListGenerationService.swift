import Foundation

@MainActor
protocol PackingListGenerationService {
    func generate(
        for trip: TripPlan,
        scope: PackingListScope,
        plannedActivities: [UUID: [String]],
        language: String,
        activities: [PackingActivity],
        calendar: Calendar,
    ) async throws -> Checklist
}

extension PackingListGenerationService {
    func generate(for trip: TripPlan, language: String, activities: [PackingActivity] = [], calendar: Calendar = .current) async throws -> Checklist {
        try await generate(for: trip, scope: .trip, plannedActivities: [:], language: language,
                           activities: activities, calendar: calendar)
    }
}

enum PackingListScope: Equatable {
    case trip
    case destination(UUID)

    func context(for trip: TripPlan) throws -> TripPlan {
        guard case let .destination(id) = self else { return trip }
        guard let destination = trip.destinations.first(where: { $0.id == id }) else {
            throw PackingListGenerationError.invalidContext
        }
        var context = trip
        context.destinations = [destination]
        context.startDate = destination.arrivalDate
        context.endDate = destination.departureDate
        return context
    }

    func existingItems(in trip: TripPlan) -> [ChecklistItem] {
        trip.checklists.filter { $0.type == .packing }.flatMap(\.items).filter { item in
            switch self {
            case .trip: true
            case let .destination(id): item.isGeneral || item.destinationIDs.contains(id)
            }
        }
    }

    var requestValue: String {
        switch self { case .trip: "trip"; case .destination: "destination" }
    }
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
