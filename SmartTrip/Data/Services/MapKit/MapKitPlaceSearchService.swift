import Foundation
import MapKit

@MainActor
final class MapKitPlaceSearchService: PlaceSearchService {
    
    func search(_ query: PlaceSearchQuery) async throws -> [PlaceCandidate] {
        try Task.checkCancellation()
        
        guard query.center.isValid,
              query.radiusMeters.isFinite,
              query.radiusMeters > 0 else {
            throw LocationSearchError.locationUnavailable
        }
        
        let center = CLLocationCoordinate2D(
            latitude: query.center.latitude,
            longitude: query.center.longitude
        )
        
        let radius = min(query.radiusMeters, 30_000)
        let categories = mapKitCategories(for: query.categories)
        let searchText = makeSearchText(from: query)
        
        let search: MKLocalSearch
        
        if searchText.isEmpty {
            let request = MKLocalPointsOfInterestRequest(
                center: center,
                radius: radius
            )
            
            if !categories.isEmpty {
                request.pointOfInterestFilter = MKPointOfInterestFilter(
                    including: categories
                )
            }
            
            search = MKLocalSearch(request: request)
        } else {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = searchText
            request.resultTypes = .pointOfInterest
            
            request.region = MKCoordinateRegion(
                center: center,
                latitudinalMeters: radius * 2,
                longitudinalMeters: radius * 2
            )
            
            if !categories.isEmpty {
                request.pointOfInterestFilter = MKPointOfInterestFilter(
                    including: categories
                )
            }
            
            search = MKLocalSearch(request: request)
        }
        
        let response = try await withTaskCancellationHandler {
            try await search.start()
        } onCancel: {
            Task { @MainActor in search.cancel() }
        }
        
        try Task.checkCancellation()
        
        let origin = CLLocation(
            latitude: query.center.latitude,
            longitude: query.center.longitude
        )
        
        return response.mapItems.compactMap { item in
            guard origin.distance(from: item.location) <= radius else {
                return nil
            }
            
            guard let candidate = makeCandidate(from: item) else {
                return nil
            }
            
            guard query.categories.isEmpty ||
                    query.categories.contains(candidate.category) else {
                return nil
            }
            
            return candidate
        }
    }
    
    private func makeCandidate(from item: MKMapItem) -> PlaceCandidate? {
        guard let name = item.name,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        
        let coordinate = GeographicCoordinate(
            latitude: item.location.coordinate.latitude,
            longitude: item.location.coordinate.longitude
        )
        
        guard coordinate.isValid else {
            return nil
        }
        
        return PlaceCandidate(
            id: UUID(),
            name: name,
            address: item.address?.fullAddress,
            coordinate: coordinate,
            category: placeCategory(from: item.pointOfInterestCategory),
            providerPlaceID: item.identifier?.rawValue
        )
    }
    
    private func makeSearchText(from query: PlaceSearchQuery) -> String {
        let text = query.text.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        
        let tags = query.tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted()
        
        return ([text] + tags)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
    
    private func mapKitCategories(
        for categories: Set<PlaceCategory>
    ) -> [MKPointOfInterestCategory] {
        guard !categories.contains(.other) else {
            return []
        }

        return categories.flatMap { category -> [MKPointOfInterestCategory] in
            switch category {
            case .landmark:
                [.landmark, .castle, .fortress, .nationalMonument]
                
            case .museum:
                [.museum]
                
            case .nature:
                [.park, .nationalPark, .beach, .campground, .hiking]
                
            case .food:
                [.restaurant, .foodMarket]
                
            case .cafe:
                [.cafe, .bakery]
                
            case .shopping:
                [.store]
                
            case .entertainment:
                [.amusementPark, .aquarium, .movieTheater, .theater, .zoo]
                
            case .nightlife:
                [.nightlife]
                
            case .viewpoint:
                if #available(iOS 27.0, *) {
                    [.scenicView]
                } else {
                    []
                }
                
            case .other:
                []
            }
        }
    }
    
    private func placeCategory(
        from category: MKPointOfInterestCategory?
    ) -> PlaceCategory {
        guard let category else {
            return .other
        }
        
        if #available(iOS 27.0, *), category == .scenicView {
            return .viewpoint
        }
        
        switch category {
        case .landmark, .castle, .fortress, .nationalMonument:
            return .landmark
            
        case .museum:
            return .museum
            
        case .park, .nationalPark, .beach, .campground, .hiking:
            return .nature
            
        case .restaurant, .foodMarket:
            return .food
            
        case .cafe, .bakery:
            return .cafe
            
        case .store:
            return .shopping
            
        case .amusementPark, .aquarium, .movieTheater, .theater, .zoo:
            return .entertainment
            
        case .nightlife:
            return .nightlife
            
        default:
            return .other
        }
    }
}
