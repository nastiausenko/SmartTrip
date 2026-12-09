@testable import SmartTrip
import XCTest

@MainActor
final class SharedAsyncRequestPoolTests: XCTestCase {
    func testBoundedFIFOAndQueuedCancellation() async throws {
        let pool = SharedAsyncRequestPool<Int, Int>(concurrency: 1, capacity: 3)
        var continuations: [Int: CheckedContinuation<Int, Error>] = [:]
        var starts: [Int] = []
        func operation(_ key: Int) async throws -> Int {
            starts.append(key)
            return try await withCheckedThrowingContinuation { continuations[key] = $0 }
        }
        let first = Task { try await pool.value(for: 1) { try await operation(1) } }
        while starts.isEmpty {
            await Task.yield()
        }
        let cancelled = Task { try await pool.value(for: 2) { try await operation(2) } }
        let third = Task { try await pool.value(for: 3) { try await operation(3) } }
        for _ in 0 ..< 10 {
            await Task.yield()
        }
        XCTAssertEqual(starts, [1])
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        continuations.removeValue(forKey: 1)?.resume(returning: 1)
        _ = try await first.value
        while starts.count < 2 {
            await Task.yield()
        }
        XCTAssertEqual(starts, [1, 3])
        continuations.removeValue(forKey: 3)?.resume(returning: 3)
        let value = try await third.value
        XCTAssertEqual(value, 3)
        pool.invalidate()
    }

    func testCapacityFailureDoesNotBlockExistingFlightAndInvalidationCancelsAll() async throws {
        let pool = SharedAsyncRequestPool<Int, Int>(concurrency: 1, capacity: 1)
        var continuation: CheckedContinuation<Int, Error>?
        let first = Task {
            try await pool.value(for: 1) { try await withCheckedThrowingContinuation { continuation = $0 } }
        }
        while continuation == nil {
            await Task.yield()
        }
        do { _ = try await pool.value(for: 2) { 2 }; XCTFail("Unbounded queue") } catch PlaceEnrichmentError.busy {}
        pool.invalidate()
        do { _ = try await first.value; XCTFail("Expected invalidation") } catch is CancellationError {}
        continuation?.resume(returning: 1)
        do { _ = try await pool.value(for: 1) { 1 }; XCTFail("Reused inactive pool") } catch is CancellationError {}
    }
}
