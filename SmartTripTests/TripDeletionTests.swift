import XCTest
import SwiftData
import SwiftUI
import UIKit
@testable import SmartTrip

@MainActor
final class TripDeletionTests: XCTestCase {
    func testDeletingTripRemovesItsDataAndKeepsOtherTrip() throws {
        let container = try ModelContainer(
            for: Trip.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let deletedTrip = makeTrip("Delete me")
        let keptTrip = makeTrip("Keep me")
        context.insert(deletedTrip)
        context.insert(keptTrip)
        try context.save()

        context.delete(deletedTrip)
        try context.save()

        let savedContext = ModelContext(container)
        XCTAssertEqual(try savedContext.fetch(FetchDescriptor<Trip>()).map(\.name), ["Keep me"])
        XCTAssertEqual(try savedContext.fetch(FetchDescriptor<Destination>()).map(\.name), ["Keep me destination"])
        XCTAssertEqual(try savedContext.fetch(FetchDescriptor<Place>()).map(\.name), ["Keep me place"])
        XCTAssertEqual(try savedContext.fetch(FetchDescriptor<Note>()).map(\.text), ["Keep me note"])

        let savedTrip = try XCTUnwrap(savedContext.fetch(FetchDescriptor<Trip>()).first)
        savedContext.delete(savedTrip)
        try savedContext.save()

        let emptyContext = ModelContext(container)
        XCTAssertEqual(try emptyContext.fetchCount(FetchDescriptor<Trip>()), 0)
        XCTAssertEqual(try emptyContext.fetchCount(FetchDescriptor<Destination>()), 0)
        XCTAssertEqual(try emptyContext.fetchCount(FetchDescriptor<Place>()), 0)
        XCTAssertEqual(try emptyContext.fetchCount(FetchDescriptor<Note>()), 0)
    }

    private func makeTrip(_ name: String) -> Trip {
        Trip(
            name: name,
            tripDescription: nil,
            destinations: [Destination(
                name: "\(name) destination",
                places: [Place(name: "\(name) place", latitude: 0, longtitude: 0, category: .landmark)]
            )],
            startDate: Date(),
            endDate: Date(),
            travelersCount: 1,
            notes: [Note(text: "\(name) note")]
        )
    }
}
