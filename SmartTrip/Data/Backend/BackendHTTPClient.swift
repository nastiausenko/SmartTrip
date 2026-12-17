import Foundation

@MainActor
final class BackendHTTPClient {
    enum Method: String {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case patch = "PATCH"
        case delete = "DELETE"
    }

    private var isActive = true

    func invalidate() {
        isActive = false
        session.invalidateAndCancel()
    }

    private let configuration: BackendConfiguration
    private let session: URLSession
    private let bearerToken: () async throws -> String?
    private let refreshBearerToken: (() async throws -> String?)?
    private let redirectDelegate = BackendRedirectDelegate()

    init(
        configuration: BackendConfiguration,
        session: URLSession? = nil,
        bearerToken: @escaping () async throws -> String? = { nil },
        refreshBearerToken: (() async throws -> String?)? = nil,
    ) {
        self.configuration = configuration
        self.bearerToken = bearerToken
        self.refreshBearerToken = refreshBearerToken
        // Do not persist credentials, cookies, or backend responses to disk.
        if let session {
            self.session = session
        } else {
            let sessionConfiguration = URLSessionConfiguration.ephemeral
            if configuration.timeout.isFinite, configuration.timeout > 0 {
                sessionConfiguration.timeoutIntervalForRequest = configuration.timeout
                sessionConfiguration.timeoutIntervalForResource = configuration.timeout
            }
            self.session = URLSession(configuration: sessionConfiguration)
        }
    }

    func json<Response: Decodable>(
        _ type: Response.Type,
        path: String,
        method: Method = .get,
        requiresAuthorization: Bool = true,
    ) async throws -> Response {
        let data = try await data(path: path, method: method, requiresAuthorization: requiresAuthorization)
        return try decode(type, from: data)
    }

    func json<Response: Decodable>(
        _ type: Response.Type,
        path: String,
        method: Method,
        body: some Encodable,
        requiresAuthorization: Bool = true,
    ) async throws -> Response {
        guard isActive else {
            throw CancellationError()
        }
        try Task.checkCancellation()
        let encoded: Data
        do { encoded = try JSONEncoder().encode(body) }
        catch { throw BackendHTTPError.encoding }
        let data = try await data(
            path: path, method: method, body: encoded, requiresAuthorization: requiresAuthorization,
        )
        return try decode(type, from: data)
    }

    func text(path: String, requiresAuthorization: Bool = true) async throws -> String {
        let data = try await data(path: path, requiresAuthorization: requiresAuthorization, accept: "text/plain")
        guard let text = String(data: data, encoding: .utf8) else {
            throw BackendHTTPError.decoding
        }
        return text
    }

    func data(
        path: String,
        method: Method = .get,
        body: Data? = nil,
        requiresAuthorization: Bool = true,
        accept: String = "application/json",
    ) async throws -> Data {
        try await requestData(
            path: path,
            method: method,
            body: body,
            requiresAuthorization: requiresAuthorization,
            accept: accept,
            refreshed: false,
        )
    }

    private func requestData(
        path: String,
        method: Method,
        body: Data?,
        requiresAuthorization: Bool,
        accept: String,
        refreshed: Bool,
    ) async throws -> Data {
        guard isActive else {
            throw CancellationError()
        }
        try Task.checkCancellation()
        var request = try URLRequest(url: configuration.url(for: path), timeoutInterval: configuration.timeout)
        request.httpMethod = method.rawValue
        request.httpBody = body
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if requiresAuthorization {
            let getToken = refreshed ? (refreshBearerToken ?? bearerToken) : bearerToken
            guard let token = try await getToken(), !token.isEmpty,
                  token.unicodeScalars
                      .allSatisfy({
                          CharacterSet(
                              charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~+/=",
                          )
                          .contains($0) })
            else {
                throw BackendHTTPError.missingBearerToken
            }
            guard isActive else {
                throw CancellationError()
            }
            try Task.checkCancellation()
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request, delegate: redirectDelegate)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled || error is CancellationError {
                throw CancellationError()
            }
            if let error = error as? URLError {
                if error.code == .timedOut {
                    throw BackendHTTPError.timedOut
                }
                throw BackendHTTPError.network(error.code)
            }
            throw BackendHTTPError.invalidResponse
        }
        guard isActive else {
            throw CancellationError()
        }
        try Task.checkCancellation()
        guard let response = result.1 as? HTTPURLResponse else {
            throw BackendHTTPError.invalidResponse
        }
        if path.hasPrefix("/api/v1/place-enrichment/") || path.hasPrefix("/api/v1/geo-entities/") {
            EnrichmentDiagnostics.event(
                "http",
                "response",
                detail: "method=\(method.rawValue) route=place_enrichment status=\(response.statusCode)",
            )
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            let isProblem = response.mimeType?.lowercased() == "application/problem+json"
            let problem = isProblem ? try? JSONDecoder().decode(BackendProblemDetails.self, from: result.0) : nil
            // Only a middleware challenge guarantees that the POST never reached the LLM.
            if requiresAuthorization, !refreshed, refreshBearerToken != nil,
               response.statusCode == 401, problem?.code == "unauthorized",
               response.value(forHTTPHeaderField: "WWW-Authenticate") == "Bearer",
               path == "/api/v1/ai/packing-list"
            {
                return try await requestData(
                    path: path,
                    method: method,
                    body: body,
                    requiresAuthorization: requiresAuthorization,
                    accept: accept,
                    refreshed: true,
                )
            }
            throw BackendHTTPError.http(
                status: response.statusCode, problem: problem,
                retryAfter: response.value(forHTTPHeaderField: "Retry-After"),
            )
        }
        return result.0
    }

    private func decode<Response: Decodable>(_ type: Response.Type, from data: Data) throws -> Response {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw BackendHTTPError.decoding }
    }
}

/// Surface redirects as HTTP errors instead of forwarding a protected request elsewhere.
private final class BackendRedirectDelegate: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void,
    ) {
        completionHandler(nil)
    }
}
