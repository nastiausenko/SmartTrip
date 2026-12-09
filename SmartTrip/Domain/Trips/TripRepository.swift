import Foundation

@MainActor
protocol TripRepository {
    func appendPackingItems(_ items: [ChecklistItem], tripID: UUID, checklistID: UUID?, createIfMissing: Bool) throws
        -> PackingListAdditionResult
    func saveChecklist(_ checklist: Checklist, tripID: UUID) throws
    func deleteChecklist(id: UUID, tripID: UUID) throws
    func fetchTrips() throws -> [TripPlan]
    func fetchTrip(id: UUID) throws -> TripPlan?
    func save(_ trip: TripPlan) throws
    func deleteTrip(id: UUID) throws
}

enum TripRepositoryError: LocalizedError, Equatable {
    case tripNotFound
    case destinationNotFound
    case invalidStoredIdentity
    case destinationBelongsToAnotherTrip

    var errorDescription: String? {
        switch self {
        case .tripNotFound: L10n.text("This trip no longer exists.")
        case .destinationNotFound: L10n.text("This destination is no longer available in this trip.")
        case .invalidStoredIdentity: L10n.text("The stored trip data could not be read.")
        case .destinationBelongsToAnotherTrip: L10n.text("This stop already belongs to another trip.")
        }
    }
}
