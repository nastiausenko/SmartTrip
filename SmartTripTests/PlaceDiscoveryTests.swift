import MapKit
@testable import SmartTrip
import XCTest

@MainActor final class PlaceDiscoveryTests: XCTestCase {
    private let center = GeographicCoordinate(latitude: 48, longitude: 2)
    private func candidate(
        _ name: String,
        id: String? = "one",
        category: PlaceCategory = .museum,
        latitude: Double = 48,
    ) -> PlaceCandidate {
        .init(
            id: UUID(),
            name: name,
            address: nil,
            coordinate: .init(latitude: latitude, longitude: 2),
            category: category,
            providerPlaceID: id,
        )
    }

    func testPOIInterestsStayStructuredRespectRadiusAndNeverFallBackToAll() throws {
        let query = PlaceSearchQuery(tags: ["History", "Family friendly"], center: center, radiusMeters: 30000)
        let request = try XCTUnwrap(MapKitPlaceSearchService.pointRequest(for: query))
        XCTAssertLessThanOrEqual(request.radius, MKLocalPointsOfInterestRequest.maxRadius)
        XCTAssertEqual(request.pointOfInterestFilter?.includes(.museum), true)
        XCTAssertEqual(request.pointOfInterestFilter?.includes(.movieTheater), false)
        XCTAssertEqual(request.pointOfInterestFilter?.includes(.store), false)
        let unsupported = try MapKitPlaceSearchService.pointRequest(for: PlaceSearchQuery(
            categories: [.other],
            center: center,
        ))
        XCTAssertNil(unsupported)
        let hard = try XCTUnwrap(MapKitPlaceSearchService.pointRequest(for: PlaceSearchQuery(
            categories: [.museum],
            tags: ["Local food"],
            center: center,
        )))
        XCTAssertEqual(hard.pointOfInterestFilter?.includes(.museum), true)
        XCTAssertEqual(hard.pointOfInterestFilter?.includes(.restaurant), false)
    }

    func testRankingUsesInterestDiversityDistanceAndHardCategories() {
        let museums = (0 ..< 5).map { candidate("Museum \($0)", id: "m\($0)") }
        let landmark = candidate("Castle", id: "castle", category: .landmark, latitude: 48.005)
        let park = candidate("Park", id: "park", category: .nature, latitude: 48.01)
        let varied = MapKitPlaceSearchService.rankedUnique(museums + [landmark], query: .init(center: center))
        XCTAssertEqual(Set(varied.prefix(2).map(\.category)).count, 2)
        let nature = MapKitPlaceSearchService.rankedUnique(
            museums + [park],
            query: .init(tags: ["Nature"], center: center),
        )
        XCTAssertEqual(nature.first?.category, .nature)
        XCTAssertEqual(
            MapKitPlaceSearchService.rankedUnique([landmark, park], query: .init(categories: [.nature], center: center))
                .map(\.name),
            ["Park"],
        )
    }

    func testLocalAliasesTransliterationAndCompatibleCategoriesPreserveProviderName() {
        let localized = candidate("Kunsthistorisches Museum", category: .landmark)
        let alias = PlaceDiscoverySuggestion(
            name: "Museum of Art History",
            category: .museum,
            internationalName: "Kunsthistorisches Museum Vienna",
            localName: "Kunsthistorisches Museum",
            aliases: ["KHM"],
        )
        XCTAssertEqual(
            PlaceDiscoveryResolver
                .match(alias, candidates: [localized], center: center, radiusMeters: 1000, excluding: [])?.name,
            localized.name,
        )
        let transliterated = PlaceDiscoverySuggestion(name: "Софія", category: .museum)
        XCTAssertNotNil(PlaceDiscoveryResolver.match(
            transliterated,
            candidates: [candidate("Sofia")],
            center: center,
            radiusMeters: 1000,
            excluding: [],
        ))
        XCTAssertNotNil(PlaceDiscoveryResolver.match(
            .init(name: "Schönbrunn", category: .landmark),
            candidates: [candidate("Schonbrunn", category: .landmark)],
            center: center,
            radiusMeters: 1000,
            excluding: [],
        ))
    }

    func testAmbiguityWrongRegionAndIncompatibleCategoriesAreRejected() {
        let suggestion = PlaceDiscoverySuggestion(name: "Museum", category: .museum)
        XCTAssertNil(PlaceDiscoveryResolver.match(
            suggestion,
            candidates: [candidate("Museum", id: "one"), candidate("Museum", id: "two", latitude: 48.001)],
            center: center,
            radiusMeters: 30000,
            excluding: [],
        ))
        XCTAssertNil(PlaceDiscoveryResolver.match(
            suggestion,
            candidates: [candidate("Museum", latitude: 55)],
            center: center,
            radiusMeters: 30000,
            excluding: [],
        ))
        XCTAssertNil(PlaceDiscoveryResolver.match(
            suggestion,
            candidates: [candidate("Museum", category: .food)],
            center: center,
            radiusMeters: 30000,
            excluding: [],
        ))
        let known = PlaceDiscoverySuggestion(name: "International museum", category: .museum, providerPlaceID: "one")
        XCTAssertEqual(
            PlaceDiscoveryResolver.match(known, candidates: [
                candidate("Local name", id: "one"),
                candidate("Other name", id: "two"),
            ], center: center, radiusMeters: 30000, excluding: [])?.providerPlaceID,
            "one",
        )
    }

    func testSharedResolverCachesQueriesButReappliesExclusionsAndDeduplication() async throws {
        let search = DiscoverySearchStub(result: [candidate("Museum")])
        let discovery = MapKitPlaceDiscoveryService(search: search)
        let suggestion = PlaceDiscoverySuggestion(name: "Museum", category: .museum)
        let first = try await discovery.resolve(
            [suggestion, suggestion],
            center: center,
            radiusMeters: 1000,
            limit: 2,
            excluding: [],
        )
        XCTAssertEqual(first.count, 1); XCTAssertEqual(search.calls, 1)
        let excluded = try await discovery.resolve(
            [suggestion],
            center: center,
            radiusMeters: 1000,
            limit: 1,
            excluding: first,
        )
        XCTAssertTrue(excluded.isEmpty); XCTAssertEqual(search.calls, 1)
    }

    func testResolverTriesLocalNameOnlyWhenPrimarySearchCannotResolve() async throws {
        let search = DiscoveryAliasSearchStub()
        let resolver = MapKitPlaceDiscoveryService(search: search)
        let suggestion = PlaceDiscoverySuggestion(
            name: "Art History Museum",
            category: .museum,
            localName: "Kunsthistorisches Museum",
            aliases: ["KHM"],
        )
        let result = try await resolver.resolve(
            [suggestion],
            center: center,
            radiusMeters: 1000,
            limit: 1,
            excluding: [],
        )
        XCTAssertEqual(result.first?.name, "Kunsthistorisches Museum")
        XCTAssertEqual(search.queries.map(\.text), ["Art History Museum", "Kunsthistorisches Museum"])
        XCTAssertEqual(search.queries.last?.categories, [.museum, .landmark])
        _ = try await resolver.resolve([suggestion], center: center, radiusMeters: 1000, limit: 1, excluding: [])
        XCTAssertEqual(search.queries.count, 2)
    }

    func testRecommendationNamesAcceptBoundedAliasesButNotInventedCoordinatesOrIDs() throws {
        let valid = Data(
            #"{"places":[{"name":"Art Museum","category":"museum","localName":"Kunstmuseum","internationalName":null,"aliases":["Art Museum Vienna"]}]}"#
                .utf8,
        )
        XCTAssertEqual(try ItineraryRecommendationNames.decode(valid).places.first?.localName, "Kunstmuseum")
        let invalid = Data(#"{"places":[{"name":"Museum","category":"museum","providerPlaceID":"invented"}]}"#.utf8)
        XCTAssertThrowsError(try ItineraryRecommendationNames.decode(invalid))
    }
}

@MainActor private final class DiscoverySearchStub: PlaceSearchService {
    let result: [PlaceCandidate]
    var calls = 0
    init(result: [PlaceCandidate]) { self.result = result }
    func search(_: PlaceSearchQuery) async throws -> [PlaceCandidate] { calls += 1; return result }
}

@MainActor private final class DiscoveryAliasSearchStub: PlaceSearchService {
    var queries: [PlaceSearchQuery] = []
    func search(_ query: PlaceSearchQuery) async throws -> [PlaceCandidate] {
        queries.append(query)
        guard query.text == "Kunsthistorisches Museum" else {
            return []
        }
        return [PlaceCandidate(
            id: UUID(),
            name: query.text,
            address: nil,
            coordinate: GeographicCoordinate(latitude: 48, longitude: 2),
            category: .landmark,
            providerPlaceID: "khm",
        )]
    }
}
