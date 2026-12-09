import Foundation
import UIKit

@MainActor
final class DestinationPhotoPrefetcher {
    private let repository: any PlaceEnrichmentRepository
    private let loader: ImageLoader
    private let pool = SharedAsyncRequestPool<PlaceEnrichmentQuery, Bool>(concurrency: 2)
    private var restored = false
    private var isActive = true
    private let language: () -> String
    private var destinations: [UUID: [DestinationPlan]] = [:]
    private var jobs: [UUID: (PlaceEnrichmentQuery, Task<Void, Never>)] = [:]

    init(repository: any PlaceEnrichmentRepository, loader: ImageLoader, language: @escaping () -> String = { Bundle.main.preferredLocalizations.first ?? "en" }) {
        self.repository = repository
        self.loader = loader
        self.language = language
    }

    // One session-owned backfill, independent of list/card appearance.
    func restore(_ trips: [TripPlan]) {
        guard isActive, !restored else { return }
        restored = true
        EnrichmentDiagnostics.event("destination_prefetch", "restore", detail: "trips=\(trips.count)")
        for trip in trips { saved(trip) }
    }

    func saved(_ trip: TripPlan) {
        guard isActive else { return }
        let removed = Set((destinations[trip.id] ?? []).map(\.id)).subtracting(trip.destinations.map(\.id))
        for id in removed { jobs.removeValue(forKey: id)?.1.cancel() }
        destinations[trip.id] = trip.destinations
        for destination in trip.destinations {
            guard destination.coordinate?.isValid == true else {
                EnrichmentDiagnostics.event("destination_prefetch", "skip", detail: "reason=no_valid_coordinate")
                continue
            }
            var query = PlaceEnrichmentQuery.destinationName(destination)
            query.language = language().split(separator: "-").first.map(String.init) ?? "en"
            guard jobs[destination.id]?.0 != query else { continue }
            jobs[destination.id]?.1.cancel()
            let request = query
            let hasManualCover = destination.coverAssetName != nil
            let task = Task { [repository, loader, pool] in
                do {
                _ = try await pool.value(for: request) {
                    for attempt in 0..<2 {
                        do {
                        try Task.checkCancellation()
                        guard let result = try await repository.details(for: request) else { return false }
                        let photos = result.photos
                        EnrichmentDiagnostics.event("destination_prefetch", "metadata", detail: "status=\(photos.status) localized_name=\(result.localizedName != nil) photos=\(photos.primary == nil ? 0 : 1)")
                        if let photo = photos.primary, !hasManualCover {
                            _ = try await loader.image(for: photo, size: CGSize(width: 300, height: 220), scale: 2)
                            EnrichmentDiagnostics.event("destination_prefetch", "image_completed")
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
                } catch {
                    EnrichmentDiagnostics.event("destination_prefetch", "failed", detail: EnrichmentDiagnostics.failure(error))
                }
            }
            jobs[destination.id] = (request, task)
        }
    }

    func deleted(_ id: UUID) {
        for destination in destinations.removeValue(forKey: id) ?? [] { jobs.removeValue(forKey: destination.id)?.1.cancel() }
    }

    func invalidate() {
        isActive = false
        for job in jobs.values { job.1.cancel() }
        jobs.removeAll()
        destinations.removeAll()
        pool.invalidate()
    }
}
