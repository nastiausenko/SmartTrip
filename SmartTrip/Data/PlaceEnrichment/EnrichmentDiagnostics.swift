import Foundation
import OSLog

enum EnrichmentDiagnostics {
    nonisolated private static let logger = Logger(subsystem: "SmartTrip", category: "PlaceEnrichment")
    nonisolated static func event(_ component: String, _ event: String, detail: String = "") {
        #if DEBUG
        logger.debug("component=\(component, privacy: .public) event=\(event, privacy: .public) \(detail, privacy: .public)")
        #endif
    }
    nonisolated static func failure(_ error: Error) -> String {
        switch error {
        case is CancellationError: return "cancelled"
        case let BackendHTTPError.http(status, _, _): return "http_\(status)"
        case BackendHTTPError.decoding: return "api_decoding"
        case BackendHTTPError.missingBearerToken: return "auth_unavailable"
        case PlaceEnrichmentError.invalidResponse: return "invalid_api_payload"
        case PlaceEnrichmentError.invalidQuery: return "invalid_query"
        case PlaceEnrichmentError.busy: return "request_queue_full"
        case let ImageLoader.Failure.rateLimited(status, _): return "image_http_\(status)_cooldown"
        case let ImageLoader.Failure.http(status): return "image_http_\(status)"
        case ImageLoader.Failure.invalidImage: return "image_decoding"
        case ImageLoader.Failure.tooLarge: return "image_size_limit"
        case is DecodingError: return "decoding"
        case let error as URLError: return "network_\(error.code.rawValue)"
        default: return "\(type(of: error))"
        }
    }
}
