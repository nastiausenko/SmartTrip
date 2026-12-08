import Foundation
import UIKit

@MainActor
final class DestinationPhotoPrefetcher {
    private let repository: any PlaceEnrichmentRepository
    private let loader: ImageLoader
    private let pool = SharedAsyncRequestPool<PlaceEnrichmentQuery, Bool>(concurrency: 2)
    private var destinations: [UUID: [DestinationPlan]] = [:]
    private var jobs: [UUID: (PlaceEnrichmentQuery, Task<Void, Never>)] = [:]

    init(repository: any PlaceEnrichmentRepository, loader: ImageLoader) {
        self.repository = repository
        self.loader = loader
    }

    func saved(_ trip: TripPlan) {
        let removed = Set((destinations[trip.id] ?? []).map(\.id)).subtracting(trip.destinations.map(\.id))
        for id in removed { jobs.removeValue(forKey: id)?.1.cancel() }
        destinations[trip.id] = trip.destinations
        for destination in trip.destinations {
            guard var query = PlaceEnrichmentQuery.destination(destination) else { continue }
            query.language = Locale.current.language.languageCode?.identifier ?? "en"
            guard jobs[destination.id]?.0 != query else { continue }
            jobs[destination.id]?.1.cancel()
            let request = query
            let task = Task { [repository, loader, pool] in
                _ = try? await pool.value(for: request) {
                    for attempt in 0..<2 {
                        do {
                        try Task.checkCancellation()
                        guard case let .resolved(identity) = try await repository.resolve(request) else { return false }
                        let photos = try await repository.primaryPhoto(for: identity, language: request.language)
                        if let photo = photos.primary {
                            _ = try await loader.image(for: photo, size: CGSize(width: 300, height: 220), scale: 2)
                            return true
                        }
                        guard photos.status == .temporarilyUnavailable else { return false }
                        guard attempt == 0 else { return false }
                        try await Task.sleep(for: .seconds(max(5, photos.retryAfterSeconds ?? 5)))
                        } catch BackendHTTPError.http(let status, _, let retry) where [429, 503].contains(status) {
                            guard attempt == 0 else { return false }
                            let formatter = DateFormatter()
                            formatter.locale = Locale(identifier: "en_US_POSIX")
                            formatter.timeZone = TimeZone(secondsFromGMT: 0)
                            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                            let delay = retry.flatMap(TimeInterval.init) ?? retry.flatMap(formatter.date(from:)).map { $0.timeIntervalSinceNow } ?? 30
                            guard delay.isFinite else { return false }
                            try await Task.sleep(for: .seconds(max(1, delay)))
                        }
                    }
                    return false
                }
            }
            jobs[destination.id] = (request, task)
        }
    }

    func deleted(_ id: UUID) {
        for destination in destinations.removeValue(forKey: id) ?? [] { jobs.removeValue(forKey: destination.id)?.1.cancel() }
    }

    func invalidate() {
        for job in jobs.values { job.1.cancel() }
        jobs.removeAll()
        destinations.removeAll()
        pool.invalidate()
    }
}
