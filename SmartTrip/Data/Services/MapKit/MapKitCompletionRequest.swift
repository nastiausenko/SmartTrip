import Foundation
import MapKit

@MainActor
final class MapKitCompletionRequest: NSObject, @preconcurrency MKLocalSearchCompleterDelegate {
    private let completer = MKLocalSearchCompleter()
    private var timeout: Task<Void, Never>?
    private var continuation: CheckedContinuation<[MKLocalSearchCompletion], Error>?

    func search(
        query: String,
        region: MKCoordinateRegion? = nil,
        pointsOfInterest: Bool = false,
        filter: MKPointOfInterestFilter? = nil,
    ) async throws -> [MKLocalSearchCompletion] {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                completer.resultTypes = pointsOfInterest ? [.pointOfInterest, .query] : .address
                completer.addressFilter = pointsOfInterest ? nil : MKAddressFilter(including: [
                    .locality,
                    .administrativeArea,
                    .subAdministrativeArea,
                ])
                completer.pointOfInterestFilter = filter
                completer.region = region ?? MKCoordinateRegion(MKMapRect.world)
                completer.regionPriority = pointsOfInterest ? .required : .default
                completer.delegate = self
                completer.queryFragment = query
                timeout = Task { [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(8)); self?
                            .finish(.failure(LocationSearchError.locationUnavailable))
                    } catch {}
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        finish(.success(completer.results))
    }

    func completer(_: MKLocalSearchCompleter, didFailWithError error: Error) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<[MKLocalSearchCompletion], Error>) {
        timeout?.cancel(); timeout = nil
        let pending = continuation
        continuation = nil
        completer.delegate = nil
        completer.cancel()
        pending?.resume(with: result)
    }
}
