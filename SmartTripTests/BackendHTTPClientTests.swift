@testable import SmartTrip
import XCTest

@MainActor
final class BackendHTTPClientTests: XCTestCase {
    private struct Payload: Codable, Equatable {
        let value: String
    }

    private func client(token: String? = nil) -> BackendHTTPClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BackendStubProtocol.self]
        return BackendHTTPClient(
            configuration: BackendConfiguration(baseURL: "http://127.0.0.1:5080"),
            session: URLSession(configuration: configuration),
            bearerToken: { token },
        )
    }

    override func tearDown() {
        BackendStubProtocol.handler = nil
        super.tearDown()
    }

    func testInvalidationDuringTokenRefreshPreventsRequest() async throws {
        var continuation: CheckedContinuation<String?, Never>?
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BackendStubProtocol.self]
        BackendStubProtocol.handler = { _ in XCTFail("Inactive session sent a request"); return nil }
        let client = BackendHTTPClient(
            configuration: BackendConfiguration(baseURL: "https://example.com"),
            session: URLSession(configuration: configuration),
            bearerToken: {
                await withCheckedContinuation { continuation = $0 }
            },
        )
        let request = Task { try await client.data(path: "/test") }
        while continuation == nil {
            await Task.yield()
        }
        client.invalidate()
        continuation?.resume(returning: "old-token")
        do { _ = try await request.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    func testMiddlewareChallengeRefreshesTokenAndRetriesPostOnlyOnce() async throws {
        var calls = 0
        var refreshes = 0
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BackendStubProtocol.self]
        BackendStubProtocol.handler = { request in
            calls += 1
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Authorization"),
                calls == 1 ? "Bearer expired" : "Bearer fresh",
            )
            return (
                401,
                ["Content-Type": "application/problem+json", "WWW-Authenticate": "Bearer"],
                Data(#"{"code":"unauthorized"}"#.utf8),
            )
        }
        let client = BackendHTTPClient(
            configuration: BackendConfiguration(baseURL: "https://example.com"),
            session: URLSession(configuration: configuration),
            bearerToken: { "expired" },
            refreshBearerToken: { refreshes += 1; return "fresh" },
        )
        do {
            _ = try await client
                .data(
                    path: "/api/v1/ai/packing-list",
                    method: .post,
                    body: Data("{}".utf8),
                ); XCTFail("Expected unauthorized")
        } catch {
            guard case BackendHTTPError.http(status: 401, problem: _, retryAfter: _) = error
            else {
                return XCTFail("Unexpected error")
            }
        }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(refreshes, 1)
    }

    func testNonChallengeFailuresNeverRetryAI() async throws {
        for status in [401, 403, 429, 503] {
            var calls = 0
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [BackendStubProtocol.self]
            BackendStubProtocol.handler = { _ in calls += 1; return (status, [:], Data()) }
            let client = BackendHTTPClient(
                configuration: BackendConfiguration(baseURL: "https://example.com"),
                session: URLSession(configuration: configuration),
                bearerToken: { "token" },
                refreshBearerToken: { XCTFail("Unexpected refresh"); return "fresh" },
            )
            do { _ = try await client.data(path: "/api/v1/ai/packing-list", method: .post); XCTFail("Expected error") }
            catch {}
            XCTAssertEqual(calls, 1)
        }
    }

    func testJSONRequestAndResponseWithBearer() async throws {
        BackendStubProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:5080/test")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
            XCTAssertEqual(request.timeoutInterval, 30)
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating: 0, count: 256)
                let count = stream.read(&bytes, maxLength: bytes.count)
                XCTAssertGreaterThan(count, 0)
                XCTAssertEqual(
                    try JSONDecoder().decode(Payload.self, from: Data(bytes.prefix(max(0, count)))),
                    Payload(value: "request"),
                )
            } else {
                XCTAssertEqual(
                    try JSONDecoder().decode(Payload.self, from: XCTUnwrap(request.httpBody)),
                    Payload(value: "request"),
                )
            }
            return (200, ["Content-Type": "application/json"], Data(#"{"value":"response"}"#.utf8))
        }
        let result = try await client(token: "test-token").json(
            Payload.self, path: "/test", method: .post, body: Payload(value: "request"),
        )
        XCTAssertEqual(result, Payload(value: "response"))
    }

    func testHealthUsesTextWithoutTokenEvenWhenTokenIsAvailable() async throws {
        BackendStubProtocol.handler = { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/plain")
            return (200, ["Content-Type": "text/plain"], Data("Healthy".utf8))
        }
        let text = try await client(token: "test-token").text(path: "/healthz", requiresAuthorization: false)
        XCTAssertEqual(text, "Healthy")
    }

    func testProtectedRequestFailsBeforeNetworkWithoutToken() async throws {
        BackendStubProtocol.handler = { _ in
            XCTFail("Missing credentials must not reach the network")
            return (200, [:], Data())
        }
        do {
            _ = try await client().data(path: "/test")
            XCTFail("Expected missing token")
        } catch BackendHTTPError.missingBearerToken {}
    }

    func testProblemDetailsPreservesStatusAndRetryAfter() async throws {
        BackendStubProtocol.handler = { _ in
            let body = #"{"type":"about:blank","title":"Limited","status":429,"detail":"Wait","instance":"/test","code":"rate_limited","traceId":"trace","errors":{"field":["Invalid"]}}"#
            return (
                429,
                ["Content-Type": "application/problem+json; charset=utf-8", "Retry-After": "12"],
                Data(body.utf8),
            )
        }
        do {
            _ = try await client().data(path: "/test", requiresAuthorization: false)
            XCTFail("Expected HTTP error")
        } catch let BackendHTTPError.http(status, problem, retryAfter) {
            XCTAssertEqual(status, 429)
            XCTAssertEqual(problem?.code, "rate_limited")
            XCTAssertEqual(problem?.traceId, "trace")
            XCTAssertEqual(problem?.errors, ["field": ["Invalid"]])
            XCTAssertEqual(retryAfter, "12")
        }
    }

    func testMalformedAndNonJSONErrorsPreserveHTTPStatus() async throws {
        for status in [401, 413, 422, 500, 502, 503, 504] {
            BackendStubProtocol.handler = { _ in
                (status, ["Content-Type": "application/problem+json"], Data("invalid JSON".utf8))
            }
            do {
                _ = try await client().data(path: "/test", requiresAuthorization: false)
                XCTFail("Expected HTTP error")
            } catch let BackendHTTPError.http(actualStatus, problem, _) {
                XCTAssertEqual(actualStatus, status)
                XCTAssertNil(problem)
            }
        }
    }

    func testInvalidSuccessJSONIsDecodingError() async throws {
        BackendStubProtocol.handler = { _ in (200, [:], Data("Healthy".utf8)) }
        do {
            _ = try await client().json(Payload.self, path: "/test", requiresAuthorization: false)
            XCTFail("Expected decoding error")
        } catch BackendHTTPError.decoding {}
    }

    func testNetworkTimeoutAndCancellationMapping() async throws {
        for code: URLError.Code in [.notConnectedToInternet, .timedOut, .cancelled] {
            BackendStubProtocol.handler = { _ in throw URLError(code) }
            do {
                _ = try await client().data(path: "/test", requiresAuthorization: false)
                XCTFail("Expected transport error")
            } catch is CancellationError {
                XCTAssertEqual(code, .cancelled)
            } catch BackendHTTPError.timedOut {
                XCTAssertEqual(code, .timedOut)
            } catch let BackendHTTPError.network(actualCode) {
                XCTAssertEqual(actualCode, code)
            }
        }
    }

    func testCancellingTaskStopsInFlightRequest() async throws {
        let started = expectation(description: "Request started")
        let stopped = expectation(description: "Request stopped")
        BackendStubProtocol.handler = { _ in
            started.fulfill()
            return nil
        }
        BackendStubProtocol.onStop = { stopped.fulfill() }
        defer { BackendStubProtocol.onStop = nil }
        let client = client()
        let task = Task { try await client.data(path: "/test", requiresAuthorization: false) }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        await fulfillment(of: [stopped], timeout: 2)
    }

    func testInvalidConfigurationAndExternalPathsAreRejected() throws {
        for base in ["http://example.com", "https://user:password@example.com", "https://example.com?token=secret"] {
            XCTAssertThrowsError(try BackendConfiguration(baseURL: base).url(for: "/healthz"))
        }
        let configuration = BackendConfiguration(baseURL: "https://example.com")
        for path in ["https://other.example/test", "//other.example/test", "/../test", "/%2e%2e/test"] {
            XCTAssertThrowsError(try configuration.url(for: path))
        }
    }
}

private final class BackendStubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, [String: String], Data)?)?
    nonisolated(unsafe) static var onStop: (() -> Void)?

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let handler = Self.handler else {
                throw URLError(.unknown)
            }
            guard let (status, headers, body) = try handler(request) else {
                return
            }
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)
            else {
                throw URLError(.badServerResponse)
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() { Self.onStop?() }
}
