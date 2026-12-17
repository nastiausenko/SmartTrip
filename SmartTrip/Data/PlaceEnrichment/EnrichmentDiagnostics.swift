import Foundation
import OSLog

enum EnrichmentDiagnostics {
    private nonisolated static let logger = Logger(subsystem: "SmartTrip", category: "PlaceEnrichment")
    nonisolated static func event(_ component: String, _ event: String, detail: String = "") {
        #if DEBUG
            logger
                .debug(
                    "component=\(component, privacy: .public) event=\(event, privacy: .public) \(detail, privacy: .public)",
                )
        #endif
    }

    nonisolated static func failure(_ error: Error) -> String {
        switch error {
        case is CancellationError: "cancelled"
        case let BackendHTTPError.http(status, _, _): "http_\(status)"
        case BackendHTTPError.decoding: "api_decoding"
        case BackendHTTPError.missingBearerToken: "auth_unavailable"
        case PlaceEnrichmentError.invalidResponse: "invalid_api_payload"
        case PlaceEnrichmentError.invalidQuery: "invalid_query"
        case PlaceEnrichmentError.busy: "request_queue_full"
        case let ImageLoader.Failure.rateLimited(status, _): "image_http_\(status)_cooldown"
        case let ImageLoader.Failure.http(status): "image_http_\(status)"
        case ImageLoader.Failure.invalidImage: "image_decoding"
        case ImageLoader.Failure.tooLarge: "image_size_limit"
        case is DecodingError: "decoding"
        case let error as URLError: "network_\(error.code.rawValue)"
        default: "\(type(of: error))"
        }
    }
}
