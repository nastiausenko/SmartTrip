@testable import SmartTrip
import SwiftData
import SwiftUI
import UIKit
import XCTest

@MainActor
final class TripDeletionTests: XCTestCase {
    func testDeletingTripRemovesItsDataAndKeepsOtherTrip() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let deletedTrip = makeTrip("Delete me")
        let keptTrip = makeTrip("Keep me")
        context.insert(deletedTrip)
        context.insert(keptTrip)
        try context.save()

        context.delete(deletedTrip)
        try context.save()

        let savedContext = ModelContext(container)
        XCTAssertEqual(try savedContext.fetch(FetchDescriptor<TripRecord>()).map(\.name), ["Keep me"])
        XCTAssertEqual(
            try savedContext.fetch(FetchDescriptor<DestinationRecord>()).map(\.name),
            ["Keep me destination"],
        )
        XCTAssertEqual(try savedContext.fetch(FetchDescriptor<PlaceRecord>()).map(\.name), ["Keep me place"])
        XCTAssertEqual(try savedContext.fetch(FetchDescriptor<NoteRecord>()).map(\.text), ["Keep me note"])

        let savedTrip = try XCTUnwrap(savedContext.fetch(FetchDescriptor<TripRecord>()).first)
        savedContext.delete(savedTrip)
        try savedContext.save()

        let emptyContext = ModelContext(container)
        XCTAssertEqual(try emptyContext.fetchCount(FetchDescriptor<TripRecord>()), 0)
        XCTAssertEqual(try emptyContext.fetchCount(FetchDescriptor<DestinationRecord>()), 0)
        XCTAssertEqual(try emptyContext.fetchCount(FetchDescriptor<PlaceRecord>()), 0)
        XCTAssertEqual(try emptyContext.fetchCount(FetchDescriptor<NoteRecord>()), 0)
    }

    private func makeTrip(_ name: String) -> TripRecord {
        TripRecord(
            name: name,
            tripDescription: nil,
            destinations: [DestinationRecord(
                name: "\(name) destination",
                places: [PlaceRecord(name: "\(name) place", latitude: 0, longitude: 0, category: .landmark)],
            )],
            startDate: Date(),
            endDate: Date(),
            travelersCount: 1,
            notes: [NoteRecord(text: "\(name) note")],
        )
    }
}
