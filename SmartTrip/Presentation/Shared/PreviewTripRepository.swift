#if DEBUG
    import Foundation

    @MainActor
    final class PreviewTripRepository: TripRepository {
        private var trips: [TripPlan]

        init(trips: [TripPlan] = []) {
            self.trips = trips
        }

        func appendPackingItems(
            _ items: [ChecklistItem],
            tripID: UUID,
            checklistID: UUID?,
            createIfMissing: Bool,
        ) throws -> PackingListAdditionResult {
            guard let index = trips.firstIndex(where: { $0.id == tripID })
            else {
                throw TripRepositoryError.tripNotFound
            }
            let trip = trips[index]
            var checklist = trip.checklists.first { $0.id == checklistID && $0.type == .packing }
                ?? trip.checklists.first { $0.type == .packing }
            let plan = try PackingListAdditionPlan(
                items: items,
                existingNames: checklist?.items.map(\.name) ?? [],
                destinationIDs: Set(trip.destinations.map(\.id)),
            )
            guard checklist != nil || createIfMissing else {
                throw PackingListAdditionError.packingListMissing
            }
            if checklist == nil {
                checklist = Checklist(name: L10n.text("Packing list"), type: .packing)
            }
            guard var checklist else {
                throw ChecklistError.notFound
            }
            checklist.items.append(contentsOf: plan.items)
            try saveChecklist(checklist, tripID: tripID)
            return PackingListAdditionResult(
                checklistID: checklist.id,
                addedCount: plan.items.count,
                skippedCount: plan.skippedCount,
            )
        }

        func saveChecklist(_ checklist: Checklist, tripID: UUID) throws {
            guard let index = trips.firstIndex(where: { $0.id == tripID })
            else {
                throw TripRepositoryError.tripNotFound
            }
            trips[index].checklists.removeAll { $0.id == checklist.id }
            trips[index].checklists.append(checklist)
        }

        func deleteChecklist(id: UUID, tripID: UUID) throws {
            guard let index = trips.firstIndex(where: { $0.id == tripID })
            else {
                throw TripRepositoryError.tripNotFound
            }
            trips[index].checklists.removeAll { $0.id == id }
        }

        func fetchTrips() throws -> [TripPlan] { trips }

        func fetchTrip(id: UUID) throws -> TripPlan? {
            trips.first { $0.id == id }
        }

        func save(_ trip: TripPlan) throws {
            try trip.validate()
            var trip = trip
            trip.checklists = trips.first(where: { $0.id == trip.id })?.checklists ?? Checklist.defaultsForNewTrip()
            trips.removeAll { $0.id == trip.id }
            trips.append(trip)
        }

        func deleteTrip(id: UUID) throws {
            trips.removeAll { $0.id == id }
        }
    }

    struct PreviewLocationSearchService: LocationSearchService {
        func search(query _: String) async throws -> [LocationCandidate] { [] }
    }
#endif
