import MapKit

struct MapKitPlaceSearchBatch {
    let items: [MKMapItem]
    var requestCount = 1
}

@MainActor protocol MapKitPlaceSearchClient {
    func countryCode(at coordinate: GeographicCoordinate) async throws -> String?
    func points(_ request: MKLocalPointsOfInterestRequest) async throws -> MapKitPlaceSearchBatch
    func search(_ request: MKLocalSearch.Request) async throws -> MapKitPlaceSearchBatch
    func autocomplete(
        text: String,
        region: MKCoordinateRegion,
        filter: MKPointOfInterestFilter?,
        limit: Int,
    ) async throws -> MapKitPlaceSearchBatch
}

extension MapKitPlaceSearchClient {
    func countryCode(at _: GeographicCoordinate) async throws -> String? { nil }
}

@MainActor struct LiveMapKitPlaceSearchClient: MapKitPlaceSearchClient {
    func countryCode(at coordinate: GeographicCoordinate) async throws -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let request = MKReverseGeocodingRequest(location: location)
        else {
            throw LocationSearchError.locationUnavailable
        }
        let items = try await withTaskCancellationHandler { try await request.mapItems } onCancel: { request.cancel() }
        try Task.checkCancellation()
        guard let code = items.first?.placemark.isoCountryCode else {
            throw LocationSearchError.locationUnavailable
        }
        return code
    }

    func points(_ request: MKLocalPointsOfInterestRequest) async throws
        -> MapKitPlaceSearchBatch { try await run(MKLocalSearch(request: request)) }
    func search(
        _ request: MKLocalSearch
            .Request,
    ) async throws -> MapKitPlaceSearchBatch { try await run(MKLocalSearch(request: request)) }
    private func run(_ search: MKLocalSearch) async throws -> MapKitPlaceSearchBatch {
        let response = try await withTaskCancellationHandler { try await search.start() } onCancel: {
            Task { @MainActor in
                search.cancel()
            }
        }
        try Task.checkCancellation()
        return MapKitPlaceSearchBatch(items: response.mapItems)
    }

    func autocomplete(
        text: String,
        region: MKCoordinateRegion,
        filter: MKPointOfInterestFilter?,
        limit: Int,
    ) async throws -> MapKitPlaceSearchBatch {
        let completions = try await MapKitCompletionRequest().search(
            query: text,
            region: region,
            pointsOfInterest: true,
            filter: filter,
        )
        var items: [MKMapItem] = []; var requests = 1
        for completion in completions.prefix(limit) {
            try Task.checkCancellation()
            let request = MKLocalSearch.Request(completion: completion)
            request.resultTypes = .pointOfInterest; request.region = region; request.regionPriority = .required
            request.pointOfInterestFilter = filter
            requests += 1
            do { items += try await search(request).items }
            catch is CancellationError { throw CancellationError() }
            catch { continue }
        }
        try Task.checkCancellation()
        return MapKitPlaceSearchBatch(items: items, requestCount: requests)
    }
}
