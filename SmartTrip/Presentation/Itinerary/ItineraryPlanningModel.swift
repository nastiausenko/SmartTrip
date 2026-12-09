import Foundation
import Observation

struct ItineraryMapStop: Identifiable, Equatable {
    let id: UUID
    let title: String
    let coordinate: GeographicCoordinate
    let number: Int
}

@MainActor @Observable final class ItineraryPlanningModel {
    var places: [SavedPlace] = []
    var accommodation: Accommodation?
    var route: ItineraryRoute?
    var routeMessage: String?
    var error: String?
    func load(
        tripID: UUID,
        destinationID: UUID,
        placesRepository: any PlacesRepository?,
        accommodationRepository: any AccommodationRepository?,
    ) {
        do {
            if let placesRepository {
                places = try placesRepository.fetchPlaces(
                    tripID: tripID,
                    destinationID: destinationID,
                )
            }
            accommodation = try accommodationRepository?.accommodation(tripID: tripID, destinationID: destinationID)
        } catch { self.error = L10n.error(error) }
    }

    func stops(for day: ItineraryDay?) -> [ItineraryMapStop] {
        (day?.items.sorted { $0.sortIndex < $1.sortIndex } ?? []).enumerated().compactMap { index, item in
            guard let coordinate = places.first(where: { $0.id == item.savedPlaceID })?.coordinate ?? item
                .placeCoordinate
            else {
                return nil
            }
            return ItineraryMapStop(id: item.id, title: item.title, coordinate: coordinate, number: index + 1)
        }
    }

    func routePoints(day: ItineraryDay?, destination: DestinationPlan) -> [GeographicCoordinate] {
        let items = day?.items ?? []
        let stops = stops(for: day)
        // Never bridge a custom/unlocated activity and imply a complete itinerary route.
        guard !items.isEmpty, stops.count == items.count else {
            return []
        }
        return [accommodation?.coordinate ?? destination.coordinate].compactMap(\.self) + stops.map(\.coordinate)
    }

    func calculate(points: [GeographicCoordinate], service: any ItineraryDirectionsService?) async {
        route = nil; routeMessage = nil
        guard points.count >= 2 else {
            return
        }
        guard let service else {
            routeMessage = L10n.text("Route unavailable"); return
        }
        do {
            let value = try await service.walkingRoute(points: points)
            try Task.checkCancellation(); route = value
        } catch is CancellationError {}
        catch {
            if !Task.isCancelled {
                routeMessage = L10n.text("Walking route unavailable. Activities are saved.")
            }
        }
    }
}
