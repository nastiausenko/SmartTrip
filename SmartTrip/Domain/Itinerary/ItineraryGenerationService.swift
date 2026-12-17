import Foundation

enum ItineraryGenerationScope: String, Codable { case selectedDay, entireStay }
struct ItineraryGenerationOptions: Codable {
    var weatherConditions = true
    var accommodationLocation = true
    var placePriorities = true
    var minimizeTravelTime = true
    var keepExistingActivities = true
}

enum ItineraryPlaceSelection: String, Codable, CaseIterable, Identifiable {
    case myPlaces, recommendedPlaces, combined
    var id: String { rawValue }
}

struct ItineraryGenerationSettings: Codable {
    let scope: ItineraryGenerationScope
    let selectedDate: String?
    let language: String
    let options: ItineraryGenerationOptions
    var placeSelection: ItineraryPlaceSelection = .myPlaces
}

struct ItineraryGenerationInput: Codable {
    let repositoryScopeID: UUID
    let tripID: UUID
    let destination: DestinationPlan
    let tripStartDate: Date?
    let tripEndDate: Date?
    let places: [SavedPlace]
    let days: [ItineraryDay]
    let accommodation: Accommodation?
    let timeZoneID: String
}

struct ItineraryProposalChange {
    enum Kind { case added, moved, removed, timeChanged, reordered }
    let activityID: UUID
    let kind: Kind
    let fromDate: String?
    let toDate: String?
}

struct ItineraryProposal {
    let input: ItineraryGenerationInput
    let settings: ItineraryGenerationSettings
    let fingerprint: String
    let days: [ItineraryDay]
    let changes: [ItineraryProposalChange]
    let warningCodes: [String]
    let responseData: Data
    var recommendedPlaces: [ItineraryItem] = []
}

enum ItineraryGenerationError: LocalizedError {
    case invalidContext, invalidResponse, staleProposal, accessDenied, recommendationsUnavailable
    var errorDescription: String? {
        switch self {
        case .invalidContext: L10n.text("Check destination dates, time zone and itinerary context.")
        case .invalidResponse: L10n.text("The itinerary proposal couldn't be verified.")
        case .staleProposal: L10n.text("The trip has changed. Generate and review a new proposal.")
        case .recommendationsUnavailable: L10n
            .text("No suitable recommendations could be verified. Try again or use My places.")
        case .accessDenied: L10n.text("Sign in to generate an itinerary.")
        }
    }
}

@MainActor protocol ItineraryGenerationService {
    func generate(
        tripID: UUID,
        destinationID: UUID,
        timeZoneID: String,
        settings: ItineraryGenerationSettings,
    ) async throws -> ItineraryProposal
}
