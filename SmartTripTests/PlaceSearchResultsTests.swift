@testable import SmartTrip
import XCTest

@MainActor
final class PlaceSearchResultsTests: XCTestCase {
    func testDuplicateProviderAndNearbyNamesAreCollapsedAndRadiusEnforced() {
        let center = GeographicCoordinate(latitude: 48, longitude: 2)
        func candidate(_ name: String, _ id: String?, latitude: Double = 48) -> PlaceCandidate {
            PlaceCandidate(
                id: UUID(),
                name: name,
                address: nil,
                coordinate: GeographicCoordinate(latitude: latitude, longitude: 2),
                category: .museum,
                providerPlaceID: id,
            )
        }
        let results = MapKitPlaceSearchService.rankedUnique([
            candidate("Museum", "a"), candidate("Localized museum", "a"),
            candidate("MUSEUM", nil), candidate("Far museum", "b", latitude: 50),
        ], query: PlaceSearchQuery(center: center, radiusMeters: 1000))
        XCTAssertEqual(results.map(\.name), ["Museum"])
    }

    func testTouristRelevancePrecedesNearbyFoodAndInterestsSelectCategories() {
        let center = GeographicCoordinate(latitude: 48, longitude: 2)
        let cafe = PlaceCandidate(
            id: UUID(),
            name: "Cafe",
            address: nil,
            coordinate: center,
            category: .cafe,
            providerPlaceID: nil,
        )
        let museum = PlaceCandidate(
            id: UUID(),
            name: "Museum",
            address: nil,
            coordinate: GeographicCoordinate(latitude: 48.005, longitude: 2),
            category: .museum,
            providerPlaceID: nil,
        )
        XCTAssertEqual(
            MapKitPlaceSearchService.rankedUnique([cafe, museum], query: PlaceSearchQuery(center: center)).first?.name,
            "Museum",
        )
        XCTAssertEqual(MapKitPlaceSearchService.interestCategories(["Local food"]), [.food, .cafe])
        XCTAssertFalse(MapKitPlaceSearchService.interestCategories([]).contains(.other))
    }
}
