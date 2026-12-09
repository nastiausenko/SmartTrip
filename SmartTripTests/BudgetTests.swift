@testable import SmartTrip
import SwiftData
import XCTest

@MainActor final class BudgetTests: XCTestCase {
    func testAllocationsDoNotIncreaseBudgetAndGeneralIsCountedOnce() {
        var state = BudgetState()
        let id = UUID()
        state.limit = 100
        state.destinationLimits[id] = 80
        state.expenses = [
            BudgetExpense(
                name: "General",
                amount: 30,
                currency: "EUR",
                category: .transport,
                date: Date(),
                status: .actual,
            ),
            BudgetExpense(
                name: "Visit",
                amount: 90,
                currency: "EUR",
                category: .activities,
                date: Date(),
                status: .planned,
                destinationID: id,
            ),
        ]
        XCTAssertEqual(state.summary().available, -20)
        XCTAssertEqual(state.summary().remaining, 70)
        XCTAssertEqual(state.summary(destinationID: id).available, -10)
        XCTAssertEqual(state.summary(general: true).spent, 30)
        XCTAssertEqual(state.summary(destinationID: id).spent, 0)
    }

    func testTotalsConversionAndStatusReplacement() {
        var state = BudgetState()
        state.limit = 100
        let value = BudgetExpense(
            name: "Ticket",
            amount: 40,
            currency: "USD",
            category: .activities,
            date: Date(),
            status: .planned,
            rate: 2,
            rateDate: "2026-12-01",
        )
        state.expenses = [value]
        XCTAssertEqual(state.summary().planned, 80)
        XCTAssertEqual(state.summary().available, 20)
        state.expenses[0].status = .actual
        XCTAssertEqual(state.summary().spent, 80)
        XCTAssertEqual(state.summary().planned, 0)
        state.expenses[0].rate = nil
        XCTAssertEqual(state.summary().missingRates, 1)
        XCTAssertEqual(state.summary().spent, 0)
        state.limit = nil
        XCTAssertNil(state.summary().remaining)
    }

    func testMigrationReopenAndDeletionPreserveExpenses() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "budget.store")
        let tripID = UUID(), destinationID = UUID()
        try autoreleasepool {
            let schema = Schema(versionedSchema: TripSchemaV5.self)
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url)],
            )
            let context = ModelContext(container)
            context.insert(TripRecord(
                id: tripID,
                name: "Trip",
                tripDescription: nil,
                destinations: [DestinationRecord(id: destinationID, name: "Paris")],
                travelersCount: 1,
                budgetAmount: 300,
                budgetCurrencyCode: "EUR",
            ))
            try context.save()
        }
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            var state = try repository.fetchBudget(tripID: tripID)
            XCTAssertEqual(state.limit, 300)
            state.destinationLimits[destinationID] = 100
            state.expenses = [BudgetExpense(
                name: "Hotel",
                amount: 120,
                currency: "EUR",
                category: .accommodation,
                date: Date(),
                status: .actual,
                destinationID: destinationID,
            )]
            try repository.saveBudget(state, tripID: tripID)
        }
        let container = try TripPersistence.makeContainer(url: url)
        let repository = SwiftDataTripRepository(container: container)
        XCTAssertEqual(try repository.fetchBudget(tripID: tripID).summary().spent, 120)
        var trip = try XCTUnwrap(repository.fetchTrip(id: tripID))
        trip.destinations = []
        try repository.save(trip)
        XCTAssertNil(try repository.fetchBudget(tripID: tripID).expenses.first?.destinationID)
        XCTAssertEqual(try repository.fetchBudget(tripID: tripID).summary().spent, 120)
        try repository.deleteTrip(id: tripID)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<BudgetRecord>()), 0)
    }

    func testInvalidAmountsAndDuplicatePlaceRejected() throws {
        var state = BudgetState()
        let placeID = UUID()
        let expense = BudgetExpense(
            name: "Museum",
            amount: 10,
            currency: "EUR",
            category: .activities,
            date: Date(),
            status: .planned,
            placeID: placeID,
        )
        state.expenses = [
            expense,
            BudgetExpense(
                name: "Again",
                amount: 10,
                currency: "EUR",
                category: .activities,
                date: Date(),
                status: .planned,
                placeID: placeID,
            ),
        ]
        XCTAssertThrowsError(try state.validate())
        state.expenses = [expense]; state.limit = -1
        XCTAssertThrowsError(try state.validate())
    }

    func testCachedRatesWorkWithoutNetworkAndIdentityConversion() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try defaults.set(
            JSONEncoder().encode(["USD-EUR-2026-12-01": ExchangeQuote(
                rate: Decimal(string: "0.9") ?? 0,
                date: "2026-12-01",
            )]),
            forKey: "budget.publicExchangeRates",
        )
        let service = FrankfurterExchangeRateService(defaults: defaults)
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-01T12:00:00Z"))
        let quote = try await service.quote(from: "USD", to: "EUR", date: date)
        XCTAssertEqual(quote.rate, Decimal(string: "0.9"))
        let same = try await service.quote(from: "EUR", to: "EUR", date: date)
        XCTAssertEqual(same.rate, 1)
    }
}
