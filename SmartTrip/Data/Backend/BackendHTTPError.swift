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
        case .notConfigured: return "Backend is not configured."
        case .invalidConfiguration: return "Backend configuration is invalid."
        case .invalidPath: return "Backend request path is invalid."
        case .missingBearerToken: return "Backend access token is missing or invalid."
        case .invalidResponse: return "Backend returned an invalid response."
        case .encoding: return "Could not encode the backend request."
        case .decoding: return "Could not decode the backend response."
        case let .http(status, _, _): return "Backend request failed (HTTP \(status))."
        case .timedOut: return "Backend request timed out."
        case let .network(code): return "Backend network error (\(code.rawValue))."
        }
    }
}
