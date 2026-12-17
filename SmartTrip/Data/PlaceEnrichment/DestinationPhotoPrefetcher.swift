import Foundation
import UIKit

@MainActor
final class DestinationPhotoPrefetcher {
    private let repository: any PlaceEnrichmentRepository
    private let loader: ImageLoader
    private let pool = SharedAsyncRequestPool<UUID, Bool>(concurrency: 2)
    private var restored = false
    private var isActive = true
    private let language: () -> String
    private var destinations: [UUID: [DestinationPlan]] = [:]
    private var jobs: [UUID: (PlaceEnrichmentQuery, Task<Void, Never>)] = [:]

    init(
        repository: any PlaceEnrichmentRepository,
        loader: ImageLoader,
        language: @escaping () -> String = { L10n.languageCode },
    ) {
        self.repository = repository
        self.loader = loader
        self.language = language
    }

    /// One session-owned backfill, independent of list/card appearance.
    func restore(_ trips: [TripPlan]) {
        guard isActive, !restored else {
            return
        }
        restored = true
        EnrichmentDiagnostics.event("destination_prefetch", "restore", detail: "trips=\(trips.count)")
        for trip in trips {
            saved(trip, previous: [])
        }
    }

    func saved(_ trip: TripPlan, previous: [DestinationPlan]? = nil) {
        guard isActive else {
            return
        }
        let old = previous ?? destinations[trip.id] ?? []
        let removed = Set((destinations[trip.id] ?? old).map(\.id)).union(old.map(\.id))
            .subtracting(trip.destinations.map(\.id))
        for id in removed {
            reset(id)
        }
        destinations[trip.id] = trip.destinations
        for destination in trip.destinations {
            let request = query(destination)
            let signature = try? PlaceResolveRequestDTO(request).associationKey
            if let previous = old.first(where: { $0.id == destination.id }),
               (try? PlaceResolveRequestDTO(query(previous)).associationKey) == signature
            {
                EnrichmentDiagnostics.event("destination_prefetch", "skip", detail: "reason=unchanged_location")
                continue
            }
            if let job = jobs[destination.id], (try? PlaceResolveRequestDTO(job.0).associationKey) == signature {
                continue
            }
            reset(destination.id)
            guard destination.coordinate?.isValid == true else {
                EnrichmentDiagnostics.event("destination_prefetch", "skip", detail: "reason=no_valid_coordinate")
                continue
            }
            // Revisions do not join a cancelled prefetch; the repository still
            // coalesces HTTP work for identical geographic queries.
            let operationID = UUID()
            let hasManualCover = destination.coverAssetName != nil
            let task = Task { [repository, loader, pool] in
                do {
                    _ = try await pool.value(for: operationID) {
                        for attempt in 0 ..< 2 {
                            do {
                                try Task.checkCancellation()
                                guard let result = try await repository.details(for: request) else {
                                    return false
                                }
                                let photos = result.photos
                                EnrichmentDiagnostics.event(
                                    "destination_prefetch",
                                    "metadata",
                                    detail: "status=\(photos.status) localized_name=\(result.localizedName != nil) photos=\(photos.primary == nil ? 0 : 1)",
                                )
                                if let photo = photos.primary, !hasManualCover {
                                    _ = try await loader.image(
                                        for: photo,
                                        size: CGSize(width: 300, height: 220),
                                        scale: 2,
                                    )
                                    EnrichmentDiagnostics.event("destination_prefetch", "image_completed")
                                    return true
                                }
                                guard photos.status == .temporarilyUnavailable, attempt == 0 else {
                                    return false
                                }
                                try await Task.sleep(for: .seconds(max(5, photos.retryAfterSeconds ?? 5)))
                            } catch let BackendHTTPError.http(status, _, retry) where [429, 503].contains(status) {
                                guard attempt == 0 else {
                                    return false
                                }
                                let formatter = DateFormatter()
                                formatter.locale = Locale(identifier: "en_US_POSIX")
                                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                                formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                                let delay = retry.flatMap(TimeInterval.init) ?? retry.flatMap(formatter.date(from:))
                                    .map(\.timeIntervalSinceNow) ?? 30
                                guard delay.isFinite else {
                                    return false
                                }
                                try await Task.sleep(for: .seconds(max(1, delay)))
                            }
                        }
                        return false
                    }
                } catch {
                    EnrichmentDiagnostics.event(
                        "destination_prefetch",
                        "failed",
                        detail: EnrichmentDiagnostics.failure(error),
                    )
                }
            }
            jobs[destination.id] = (request, task)
        }
    }

    private func query(_ destination: DestinationPlan) -> PlaceEnrichmentQuery {
        var request = PlaceEnrichmentQuery.destinationName(destination)
        request.language = language().split(separator: "-").first.map(String.init) ?? "en"
        return request
    }

    private func reset(_ id: UUID) {
        jobs.removeValue(forKey: id)?.1.cancel()
        repository.resetAssociation(for: .destination(id))
        EnrichmentDiagnostics.event("destination_prefetch", "association_reset")
    }

    func deleted(_ id: UUID) {
        for destination in destinations.removeValue(forKey: id) ?? [] {
            reset(destination.id)
        }
    }

    func invalidate() {
        isActive = false
        for job in jobs.values {
            job.1.cancel()
        }
        jobs.removeAll()
        destinations.removeAll()
        pool.invalidate()
    }
}
