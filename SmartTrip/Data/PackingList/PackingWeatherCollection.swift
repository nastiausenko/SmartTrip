import Foundation

/// The existing weather cache shares in-flight work. Stop waiting without cancelling another consumer's fetch.
@MainActor
final class PackingWeatherCollection {
    private var continuation: CheckedContinuation<[PackingWeatherDTO], Error>?
    private var worker: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var summaries: [PackingWeatherDTO] = []

    func collect(
        destinations: [DestinationPlan], service: any WeatherService, calendar: Calendar, timeout: Duration,
    ) async throws -> [PackingWeatherDTO] {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError()); return
                }
                self.continuation = continuation
                worker = Task {
                    for (index, destination) in destinations.enumerated() {
                        guard !Task.isCancelled else {
                            return
                        }
                        guard destination.coordinate?.isValid == true,
                              destination.arrivalDate != nil, destination.departureDate != nil
                        else {
                            continue
                        }
                        do {
                            let weather = try await service.weather(for: destination, calendar: calendar)
                            guard !Task.isCancelled else {
                                return
                            }
                            summaries += PackingWeatherAggregation.summaries(weather, destinationRef: "d\(index + 1)")
                        } catch {
                            guard !Task.isCancelled else {
                                return
                            }
                            // Optional weather failures must not prevent generation.
                        }
                    }
                    finish(.success(summaries))
                }
                deadline = Task {
                    do { try await Task.sleep(for: timeout) } catch { return }
                    finish(.success(summaries))
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<[PackingWeatherDTO], Error>) {
        guard let continuation else {
            return
        }
        self.continuation = nil
        worker?.cancel(); worker = nil
        deadline?.cancel(); deadline = nil
        continuation.resume(with: result)
    }
}
