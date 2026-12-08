import Foundation

enum ItineraryGenerationScope: String, Codable { case selectedDay, entireStay }
struct ItineraryGenerationOptions: Codable {
    var weatherConditions = true
    var accommodationLocation = true
    var placePriorities = true
    var minimizeTravelTime = true
    var keepExistingActivities = true
}
struct ItineraryGenerationSettings: Codable {
    let scope: ItineraryGenerationScope
    let selectedDate: String?
    let language: String
    let options: ItineraryGenerationOptions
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
}
enum ItineraryGenerationError: LocalizedError {
    case invalidContext, invalidResponse, staleProposal, accessDenied
    var errorDescription: String? {
        switch self {
        case .invalidContext: "Check destination dates, time zone and itinerary context."
        case .invalidResponse: "The itinerary proposal couldn't be verified."
        case .staleProposal: "The trip has changed. Generate and review a new proposal."
        case .accessDenied: "Sign in to generate an itinerary."
        }
    }
}
@MainActor protocol ItineraryGenerationService {
    func generate(tripID: UUID, destinationID: UUID, timeZoneID: String, settings: ItineraryGenerationSettings) async throws -> ItineraryProposal
}
