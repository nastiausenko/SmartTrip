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
        let exploring = query.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let defaults = Self.interestCategories(query.tags)
        let categories = mapKitCategories(for: query.categories.isEmpty && exploring ? defaults : query.categories)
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
        
        let candidates: [PlaceCandidate] = response.mapItems.compactMap { item in
            guard (!exploring || item.pointOfInterestCategory != nil),
                  origin.distance(from: item.location) <= radius else {
                return nil
            }
            
            guard let candidate = makeCandidate(from: item) else {
                return nil
            }
            
            guard !exploring || candidate.category != .other else { return nil }
            guard query.categories.isEmpty ||
                    query.categories.contains(candidate.category) else {
                return nil
            }
            
            return candidate
        }
        return Self.rankedUnique(candidates, query: query)
    }
    
    static func interestCategories(_ tags: Set<String>) -> Set<PlaceCategory> {
        var categories: Set<PlaceCategory> = []
        for tag in tags {
            switch tag.lowercased() {
            case "architecture", "history": categories.formUnion([.landmark, .museum])
            case "art", "culture": categories.formUnion([.museum, .landmark, .entertainment])
            case "nature": categories.insert(.nature)
            case "local food": categories.formUnion([.food, .cafe])
            case "photography": categories.formUnion([.landmark, .nature, .viewpoint])
            case "family friendly": categories.formUnion([.museum, .nature, .entertainment])
            default: break
            }
        }
        return categories.isEmpty ? [.landmark, .museum, .nature, .entertainment, .viewpoint] : categories
    }

    // MapKit supplies localized names when available; retain its original name otherwise.
    // Category relevance and provider order precede proximity; MapKit exposes no popularity score.
    static func rankedUnique(_ candidates: [PlaceCandidate], query: PlaceSearchQuery) -> [PlaceCandidate] {
        var unique: [PlaceCandidate] = []
        for candidate in candidates {
            guard candidate.coordinate.isValid, !candidate.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let location = CLLocation(latitude: candidate.coordinate.latitude, longitude: candidate.coordinate.longitude)
            let origin = CLLocation(latitude: query.center.latitude, longitude: query.center.longitude)
            guard origin.distance(from: location) <= min(query.radiusMeters, 30_000) else { continue }
            let duplicate = unique.contains { saved in
                if let id = saved.providerPlaceID, let other = candidate.providerPlaceID, id == other { return true }
                return saved.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                    == candidate.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                    && location.distance(from: CLLocation(latitude: saved.coordinate.latitude, longitude: saved.coordinate.longitude)) <= 30
            }
            if !duplicate { unique.append(candidate) }
        }
        guard query.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return unique }
        func score(_ candidate: PlaceCandidate) -> Int {
            switch candidate.category {
            case .landmark, .museum, .viewpoint: return 3
            case .nature, .entertainment: return 2
            default: return 1
            }
        }
        return unique.enumerated().sorted {
            let left = score($0.element), right = score($1.element)
            return left == right ? $0.offset < $1.offset : left > right
        }.map(\.element)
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
