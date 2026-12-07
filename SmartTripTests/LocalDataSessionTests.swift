import XCTest
import SwiftData
@testable import SmartTrip

@MainActor
final class LocalDataSessionTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testLegacySnapshotIncludesCommittedWALWhileSourceRemainsOpen() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appending(path: "default.store")
        let container = try TripPersistence.makeContainer(url: legacy)
        let original = SwiftDataTripRepository(container: container)
        let trip = TripPlan(name: "Committed WAL", coverPhotoData: Data(repeating: 17, count: 1_500_000))
        try original.save(trip)
        let saved = try XCTUnwrap(original.fetchTrip(id: trip.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path + "-wal"))
        let factory = LocalStoreFactory(root: root.appending(path: "scopes"), legacyURL: legacy)
        let migrated = SwiftDataTripRepository(container: try factory.open(.guest))
        XCTAssertEqual(try migrated.fetchTrip(id: trip.id), saved)
        XCTAssertEqual(try original.fetchTrip(id: trip.id), saved)
    }

    func testGuestAndAccountsRemainIsolatedAfterLogoutAndReopening() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let factory = LocalStoreFactory(root: root, legacyURL: root.appending(path: "absent.store"))
        let session = LocalDataSession(factory: factory)
        let a = LocalDataScope.account(projectID: "dev", uid: "../../A")
        let b = LocalDataScope.account(projectID: "dev", uid: "B")
        session.switchStore(to: .guest)
        let guest = try XCTUnwrap(session.dependencies).tripRepository
        try guest.save(TripPlan(name: "Guest"))
        let guestIdentity = session.identity
        session.switchStore(to: a)
        XCTAssertNotEqual(session.identity, guestIdentity)
        XCTAssertThrowsError(try guest.save(TripPlan(name: "Stale")))
        let accountA = try XCTUnwrap(session.dependencies).tripRepository
        XCTAssertTrue(try accountA.fetchTrips().isEmpty)
        try accountA.save(TripPlan(name: "A"))
        session.switchStore(to: .guest)
        XCTAssertEqual(try session.dependencies?.tripRepository.fetchTrips().map(\.name), ["Guest"])
        session.switchStore(to: b)
        XCTAssertTrue(try XCTUnwrap(session.dependencies).tripRepository.fetchTrips().isEmpty)
        session.switchStore(to: a)
        XCTAssertEqual(try session.dependencies?.tripRepository.fetchTrips().map(\.name), ["A"])
        XCTAssertNotEqual(factory.storeURL(for: a), factory.storeURL(for: .account(projectID: "prod", uid: "../../A")))
    }

    func testFailedSwitchDoesNotExposePreviousStore() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let factory = LocalStoreFactory(root: root, legacyURL: root.appending(path: "absent.store"))
        let session = LocalDataSession(factory: factory)
        session.retry()
        let previous = try XCTUnwrap(session.dependencies).tripRepository
        let scope = LocalDataScope.account(projectID: "dev", uid: "broken")
        try Data().write(to: factory.storeURL(for: scope).deletingLastPathComponent().deletingLastPathComponent())
        session.switchStore(to: scope)
        XCTAssertNil(session.dependencies)
        XCTAssertNotNil(session.error)
        XCTAssertThrowsError(try previous.fetchTrips())
    }

    func testInvalidationCancelsOperationAndRejectsLateResult() async throws {
        let lifetime = SessionLifetime()
        var continuation: CheckedContinuation<Int, Never>?
        let operation = Task {
            try await lifetime.run { await withCheckedContinuation { continuation = $0 } }
        }
        while continuation == nil { await Task.yield() }
        lifetime.invalidate()
        continuation?.resume(returning: 42)
        do { _ = try await operation.value; XCTFail("Late result accepted") }
        catch { XCTAssertTrue(error is CancellationError) }
        do { _ = try await lifetime.run { 1 }; XCTFail("Inactive session accepted work") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    func testCorruptLegacyStoreNeverPublishesGuestAndCanRetry() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appending(path: "legacy.store")
        try Data("invalid database".utf8).write(to: legacy)
        let factory = LocalStoreFactory(root: root.appending(path: "scopes"), legacyURL: legacy)
        XCTAssertThrowsError(try factory.open(.guest))
        XCTAssertFalse(FileManager.default.fileExists(atPath: factory.storeURL(for: .guest).path))
        XCTAssertEqual(try Data(contentsOf: legacy), Data("invalid database".utf8))
        try FileManager.default.removeItem(at: legacy)
        XCTAssertNoThrow(try factory.open(.guest))
    }
}
