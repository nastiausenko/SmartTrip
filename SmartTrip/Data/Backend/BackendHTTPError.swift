import Foundation

struct BackendProblemDetails: Decodable, Sendable {
    let type: String?
    let title: String?
    let status: Int?
    let detail: String?
    let instance: String?
    let code: String?
    let traceId: String?
    let errors: [String: [String]]?
}

enum BackendHTTPError: Error, LocalizedError {
    case notConfigured
    case invalidConfiguration
    case invalidPath
    case missingBearerToken
    case invalidResponse
    case encoding
    case decoding
    case http(status: Int, problem: BackendProblemDetails?, retryAfter: String?)
    case timedOut
    case network(URLError.Code)

    var errorDescription: String? {
        switch self {
        case .notConfigured: L10n.text("Backend is not configured.")
        case .invalidConfiguration: L10n.text("Backend configuration is invalid.")
        case .invalidPath: L10n.text("Backend request path is invalid.")
        case .missingBearerToken: L10n.text("Backend access token is missing or invalid.")
        case .invalidResponse: L10n.text("Backend returned an invalid response.")
        case .encoding: L10n.text("Could not encode the backend request.")
        case .decoding: L10n.text("Could not decode the backend response.")
        case let .http(status, _, _): L10n.format("Backend request failed (HTTP %@).", String(describing: status))
        case .timedOut: L10n.text("Backend request timed out.")
        case let .network(code): L10n.format("Backend network error (%@).", String(describing: code.rawValue))
        }
    }
}
