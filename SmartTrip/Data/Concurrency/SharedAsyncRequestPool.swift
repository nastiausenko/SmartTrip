import Foundation

/// FIFO, bounded single-flight with independently cancellable waiters.
@MainActor
final class SharedAsyncRequestPool<Key: Hashable, Value> {
    private struct Flight {
        let token: UUID
        let operation: @MainActor () async throws -> Value
        var waiters: [UUID: CheckedContinuation<Value, Error>]
        var task: Task<Void, Never>?
    }

    private let concurrency: Int
    private let capacity: Int
    private var flights: [Key: Flight] = [:]
    private var queue: [Key] = []
    private var running: Set<UUID> = []
    private var isActive = true

    init(concurrency: Int, capacity: Int = 64) {
        self.concurrency = max(1, concurrency)
        self.capacity = max(1, capacity)
    }

    func value(for key: Key, operation: @escaping @MainActor () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        guard isActive else {
            throw CancellationError()
        }
        let waiter = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard isActive, !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if flights[key] != nil {
                    flights[key]?.waiters[waiter] = continuation
                } else {
                    guard flights.count < capacity else {
                        continuation.resume(throwing: PlaceEnrichmentError.busy)
                        return
                    }
                    flights[key] = Flight(token: UUID(), operation: operation, waiters: [waiter: continuation])
                    queue.append(key)
                    startNext()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(waiter: waiter, key: key) }
        }
    }

    func invalidate() {
        isActive = false
        let pending = flights.values
        flights.removeAll()
        queue.removeAll()
        for flight in pending {
            flight.task?.cancel()
            for waiter in flight.waiters.values {
                waiter.resume(throwing: CancellationError())
            }
        }
    }

    private func startNext() {
        while isActive, running.count < concurrency, !queue.isEmpty {
            let key = queue.removeFirst()
            guard let flight = flights[key], flight.task == nil else {
                continue
            }
            running.insert(flight.token)
            flights[key]?.task = Task { @MainActor [weak self] in
                let result: Result<Value, Error>
                do {
                    try Task.checkCancellation()
                    result = try await .success(flight.operation())
                } catch {
                    result = .failure(error)
                }
                self?.finish(key: key, token: flight.token, result: result)
            }
        }
    }

    private func finish(key: Key, token: UUID, result: Result<Value, Error>) {
        running.remove(token)
        if let flight = flights[key], flight.token == token {
            flights[key] = nil
            for waiter in flight.waiters.values {
                waiter.resume(with: result)
            }
        }
        startNext()
    }

    private func cancel(waiter: UUID, key: Key) {
        guard let continuation = flights[key]?.waiters.removeValue(forKey: waiter) else {
            return
        }
        continuation.resume(throwing: CancellationError())
        if flights[key]?.waiters.isEmpty == true {
            let task = flights[key]?.task
            flights[key] = nil
            queue.removeAll { $0 == key }
            task?.cancel()
            startNext()
        }
    }
}
