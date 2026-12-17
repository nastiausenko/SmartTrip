import MapKit
@testable import SmartTrip
import XCTest

@MainActor final class PlacesSearchPipelineTests: XCTestCase {
    private let center = GeographicCoordinate(latitude: 50.42929, longitude: 30.53806)
    private func item(
        _ name: String?,
        _ category: MKPointOfInterestCategory?,
        latitude: Double = 50.42929,
    ) -> MKMapItem {
        let value = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(
            latitude: latitude,
            longitude: 30.53806,
        )))
        value.name = name; value.pointOfInterestCategory = category; return value
    }

    func testSparsePOIPoolExpandsToUserRadiusWithBoundedCallsAndCachesStages() async throws {
        let transport = PipelineClient()
        let nearby = item("Nearby museum", .museum)
        let distant = item("Museum beyond two kilometres", .museum, latitude: 50.52)
        transport.poi = [nearby]
        transport.full = [
            nearby,
            distant,
            item("Wrong region", .museum, latitude: 55),
            item("", .museum),
            item("Unknown type", nil),
        ]
        var traces: [PlaceSearchDiagnostics] = []
        let service = MapKitPlaceSearchService(client: transport, diagnostics: { traces.append($0) })
        let query = PlaceSearchQuery(center: center, radiusMeters: 30000)
        let results = try await service.search(query)
        XCTAssertEqual(Set(results.map(\.name)), ["Nearby museum", "Museum beyond two kilometres"])
        XCTAssertEqual(transport.pointsCalls, 1); XCTAssertEqual(transport.searches.count, 4)
        XCTAssertTrue(
            transport.searches
                .allSatisfy { $0.region.span.latitudeDelta > 0.4 && $0.regionPriority == .required },
        )
        let trace = try XCTUnwrap(traces.last)
        XCTAssertEqual(trace.mapKitCount, 21); XCTAssertEqual(trace.mappedCount, 17)
        XCTAssertEqual(trace.geographicCount, 13); XCTAssertEqual(trace.categoryCount, 9)
        XCTAssertEqual(trace.deduplicatedCount, 2); XCTAssertEqual(trace.rankedCount, 2)
        XCTAssertEqual(trace.rankingRadiusMeters, 30000)
        _ = try await service.search(query)
        XCTAssertEqual(transport.searches.count, 4); XCTAssertEqual(traces.last?.cacheHit, true); XCTAssertEqual(
            traces.last?.networkRequests,
            0,
        )
    }

    func testTypingCompletesPrefixAndAllKeepsUnmappedPOIWhileCategoriesStayStrict() async throws {
        let transport = PipelineClient()
        transport.full = [item("Far away", .restaurant, latitude: 55)]
        transport.completed = [item("Музей Ханенків", .museum), item("Unclassified POI", nil)]
        let service = MapKitPlaceSearchService(client: transport)
        let all = try await service.search(.init(text: "Ханен", center: center, radiusMeters: 30000))
        XCTAssertEqual(Set(all.map(\.name)), ["Музей Ханенків", "Unclassified POI"])
        XCTAssertEqual(transport.autocompleteCalls, 1); XCTAssertEqual(transport.completionLimit, 3)
        XCTAssertNil(transport.searches.first?.pointOfInterestFilter)
        let strict = try await service.search(.init(
            text: "Ханен",
            categories: [.museum],
            center: center,
            radiusMeters: 30000,
        ))
        XCTAssertEqual(strict.map(\.name), ["Музей Ханенків"])
        XCTAssertEqual(transport.searches.last?.pointOfInterestFilter?.includes(.museum), true)
        _ = try await service.search(.init(text: "Ханенків", center: center, radiusMeters: 30000))
        XCTAssertEqual(transport.autocompleteCalls, 3) // Exact query cache keys never reuse a different prefix.
    }

    func testFullTextModeAndAutocompleteFailurePreserveFullSearch() async throws {
        let transport = PipelineClient(); transport.full = [item("Museum", .museum)]; transport.autoFails = true
        let service = MapKitPlaceSearchService(client: transport)
        let results = try await service.search(.init(text: "museum", center: center))
        XCTAssertEqual(results.count, 1)
        let count = transport.autocompleteCalls
        _ = try await service.search(.init(text: "museum", center: center, usesAutocomplete: false))
        XCTAssertEqual(transport.autocompleteCalls, count)
    }

    func testCancellationStopsPipelineAndDoesNotFillCache() async throws {
        let transport = PipelineClient(); transport.hold = true
        let service = MapKitPlaceSearchService(client: transport)
        let task = Task { try await service.search(PlaceSearchQuery(text: "муз", center: center)) }
        while transport.searches.isEmpty {
            await Task.yield()
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("Accepted cancellation") } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(transport.autocompleteCalls, 0)
        transport.hold = false; transport.full = [item("Museum", .museum)]
        _ = try await service.search(.init(text: "муз", center: center))
        XCTAssertEqual(transport.searches.count, 2)
    }

    func testViewModelDebounceOnlySendsSettledQuery() async throws {
        let spy = DebouncePlacesSpy()
        let model = PlacesViewModel(tripID: UUID(), destinationID: UUID())
        model.searchText = "муз"
        let first = Task { await model.search(using: spy, near: center) }
        try await Task.sleep(for: .milliseconds(30)); first.cancel()
        model.searchText = "музе"
        let second = Task { await model.search(using: spy, near: center) }
        await first.value; await second.value
        XCTAssertEqual(spy.queries, ["музе"])
    }

    func testCountryFilterRejectsNeighbourAndUnknownCountry() {
        XCTAssertTrue(MapKitPlaceSearchService.matchesCountry("ua", expected: "UA"))
        XCTAssertFalse(MapKitPlaceSearchService.matchesCountry("SK", expected: "UA"))
        XCTAssertFalse(MapKitPlaceSearchService.matchesCountry(nil, expected: "UA"))
    }

    func testProviderAlternateIDsDeduplicateLocalizedResults() {
        let point = center
        let original = PlaceCandidate(
            id: UUID(),
            name: "Original",
            address: nil,
            coordinate: point,
            category: .museum,
            providerPlaceID: "old",
        )
        let localized = PlaceCandidate(
            id: UUID(),
            name: "Localized",
            address: nil,
            coordinate: point,
            category: .museum,
            providerPlaceID: "new",
            alternateProviderIDs: ["old"],
        )
        XCTAssertTrue(PlaceDiscoveryResolver.samePlace(original, localized))
        XCTAssertEqual(
            MapKitPlaceSearchService.rankedUnique([original, localized], query: .init(center: center)).count,
            1,
        )
    }
}

@MainActor private final class PipelineClient: MapKitPlaceSearchClient {
    var poi: [MKMapItem] = [], full: [MKMapItem] = [], completed: [MKMapItem] = []
    var pointsCalls = 0, autocompleteCalls = 0, completionLimit = 0
    var searches: [MKLocalSearch.Request] = []
    var hold = false, autoFails = false
    func points(_: MKLocalPointsOfInterestRequest) async throws -> MapKitPlaceSearchBatch { pointsCalls +=
        1; return .init(items: poi)
    }

    func search(_ request: MKLocalSearch.Request) async throws -> MapKitPlaceSearchBatch { searches
        .append(request); if hold {
            try await Task.sleep(for: .seconds(10))
        }; return .init(items: full)
    }

    func autocomplete(
        text _: String,
        region _: MKCoordinateRegion,
        filter _: MKPointOfInterestFilter?,
        limit: Int,
    ) async throws -> MapKitPlaceSearchBatch {
        autocompleteCalls += 1; completionLimit = limit
        if autoFails {
            throw LocationSearchError.locationUnavailable
        }
        return .init(items: completed)
    }
}

@MainActor private final class DebouncePlacesSpy: PlaceSearchService {
    var queries: [String] = []
    func search(_ query: PlaceSearchQuery) async throws -> [PlaceCandidate] { queries.append(query.text); return [] }
}
