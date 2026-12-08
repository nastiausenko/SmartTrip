import XCTest
import SwiftData
@testable import SmartTrip

@MainActor
final class PlaceEnrichmentRepositoryTests: XCTestCase {
    private let entityID = UUID()
    private let imageID = UUID()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    override func tearDown() {
        EnrichmentTestProtocol.handler = nil
        EnrichmentTestProtocol.onStop = nil
        super.tearDown()
    }

    private func repository(now: (() -> Date)? = nil) -> BackendPlaceEnrichmentRepository {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EnrichmentTestProtocol.self]
        let client = BackendHTTPClient(configuration: BackendConfiguration(baseURL: "https://backend.example"),
                                       session: URLSession(configuration: configuration), bearerToken: { "backend-token" })
        return BackendPlaceEnrichmentRepository(client: client, now: now ?? { self.start })
    }

    private var query: PlaceEnrichmentQuery {
        PlaceEnrichmentQuery(name: "Paris", kind: .city, coordinate: GeographicCoordinate(latitude: 48.8566, longitude: 2.3522), countryCode: "FR")
    }

    func testResolveMappingAssociationsAndPhotoReuseAcrossScreensAndLanguages() async throws {
        var posts = 0
        var gets = 0
        let resolution = try resolutionJSON()
        let photos = try photosJSON()
        EnrichmentTestProtocol.handler = { request, stub in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer backend-token")
            if request.httpMethod == "POST" {
                posts += 1
                let body = try? JSONSerialization.jsonObject(with: EnrichmentTestProtocol.body(request)) as? [String: Any]
                XCTAssertNil(body?["reference"])
                XCTAssertNil(body?["providerPlaceID"])
                stub.finish(data: resolution)
            } else {
                gets += 1
                XCTAssertTrue(request.url?.query?.contains("include=photos") == true)
                XCTAssertFalse(request.url?.query?.contains("photoLimit=1") == true)
                stub.finish(data: photos)
            }
        }
        var clock = start
        let repository = repository(now: { clock })
        var first = query
        first.reference = .mapKitPlace("local-apple-id")
        guard case let .resolved(identity) = try await repository.resolve(first) else { return XCTFail("Expected resolved") }
        XCTAssertEqual(identity.entityID, entityID)
        _ = try await repository.photos(for: identity, language: "uk")
        clock = start.addingTimeInterval(901)
        first.language = "en"
        _ = try await repository.resolve(first)
        let reused = try await repository.photos(for: identity, language: "en")
        XCTAssertEqual(posts, 1)
        XCTAssertEqual(gets, 1)
        XCTAssertEqual(reused.primary?.author, "Example author")
        XCTAssertEqual(reused.primary?.license, "CC BY-SA 4.0")
        XCTAssertEqual(reused.primary?.attribution, "Example author / CC BY-SA 4.0")
        XCTAssertNotNil(reused.primary?.licenseURL)
        first.coordinate = GeographicCoordinate(latitude: 49, longitude: 3)
        _ = try await repository.resolve(first)
        XCTAssertEqual(posts, 2, "Edited places must not reuse a stale local association")
        repository.invalidate()
    }

    func testAmbiguousAndNotFoundDoNotInventAnIdentityOrFetchPhotos() async throws {
        var calls = 0
        let ambiguous = try resolutionJSON(status: "ambiguous")
        let missing = try resolutionJSON(status: "notFound")
        EnrichmentTestProtocol.handler = { request, stub in
            calls += 1
            XCTAssertEqual(request.httpMethod, "POST")
            stub.finish(data: calls == 1 ? ambiguous : missing)
        }
        var clock = start
        let repository = repository(now: { clock })
        guard case let .ambiguous(candidates) = try await repository.resolve(query) else { return XCTFail("Expected ambiguity") }
        XCTAssertEqual(candidates.first?.wikidataID, "Q90")
        _ = try await repository.resolve(query)
        XCTAssertEqual(calls, 1)
        clock = clock.addingTimeInterval(61)
        guard case .notFound = try await repository.resolve(query) else { return XCTFail("Expected missing") }
        repository.invalidate()
    }

    func testPhotoStatusesPartialTTLAndUnknownStatus() async throws {
        var clock = start
        let identity = PlaceEntityIdentity(entityID: entityID, wikidataID: "Q90")
        let partial = try photosJSON(complete: false)
        let complete = try photosJSON()
        var calls = 0
        EnrichmentTestProtocol.handler = { _, stub in
            calls += 1
            stub.finish(data: calls == 1 ? partial : complete)
        }
        let repository = repository(now: { clock })
        let first = try await repository.photos(for: identity, language: "uk")
        XCTAssertFalse(first.isComplete)
        XCTAssertEqual(first.status, .available)
        XCTAssertNotNil(first.primary)
        _ = try await repository.photos(for: identity, language: "en")
        XCTAssertEqual(calls, 1)
        clock = clock.addingTimeInterval(6)
        let refreshed = try await repository.photos(for: identity, language: "uk")
        XCTAssertTrue(refreshed.isComplete)
        XCTAssertEqual(calls, 2)
        clock = start.addingTimeInterval(3601)
        _ = try await repository.photos(for: identity, language: "uk")
        XCTAssertEqual(calls, 3)
        repository.invalidate()

        for (status, expected) in [("missing", PlacePhotoEnrichment.Status.missing), ("temporarilyUnavailable", .temporarilyUnavailable), ("futureStatus", .unknown("futureStatus"))] {
            let data = try photosJSON(status: status)
            EnrichmentTestProtocol.handler = { _, stub in stub.finish(data: data) }
            let other = self.repository()
            let value = try await other.photos(for: identity, language: "uk")
            XCTAssertEqual(value.status, expected)
            XCTAssertNil(value.primary)
            other.invalidate()
        }
    }

    func testMalformedPayloadAndEntityMismatchAreRejectedWithoutCaching() async throws {
        let invalid = try photosJSON(responseEntity: UUID())
        let valid = try photosJSON()
        var calls = 0
        EnrichmentTestProtocol.handler = { _, stub in
            calls += 1
            stub.finish(data: calls == 1 ? invalid : valid)
        }
        let repository = repository()
        let identity = PlaceEntityIdentity(entityID: entityID, wikidataID: "Q90")
        do {
            _ = try await repository.photos(for: identity, language: "uk")
            XCTFail("Wrong entity accepted")
        } catch PlaceEnrichmentError.invalidResponse { }
        _ = try await repository.photos(for: identity, language: "uk")
        XCTAssertEqual(calls, 2)
        let badLicense = try photosJSON(license: "")
        EnrichmentTestProtocol.handler = { _, stub in stub.finish(data: badLicense) }
        let other = self.repository()
        do {
            _ = try await other.photos(for: identity, language: "uk")
            XCTFail("Missing license accepted")
        } catch PlaceEnrichmentError.invalidResponse { }
        repository.invalidate()
        other.invalidate()
    }

    func testHTTPFailuresCooldownAnd404ForgetConfirmedAssociation() async throws {
        var clock = start
        var calls = 0
        let resolution = try resolutionJSON()
        EnrichmentTestProtocol.handler = { request, stub in
            calls += 1
            if request.httpMethod == "POST" { stub.finish(data: resolution) }
            else { stub.finish(status: 404, data: Data(#"{"code":"geo_entity_not_found"}"#.utf8)) }
        }
        let repository = repository(now: { clock })
        var request = query
        request.reference = .savedPlace(UUID())
        guard case let .resolved(identity) = try await repository.resolve(request) else { return XCTFail("No identity") }
        do {
            _ = try await repository.photos(for: identity, language: "uk")
            XCTFail("Expected 404")
        } catch BackendHTTPError.http(status: 404, problem: _, retryAfter: _) { }
        _ = try await repository.resolve(request)
        XCTAssertEqual(calls, 3)
        var failures = 0
        EnrichmentTestProtocol.handler = { _, stub in
            failures += 1
            stub.finish(status: 429, headers: ["Content-Type": "application/problem+json", "Retry-After": "30"], data: Data(#"{"code":"rate_limit_exceeded"}"#.utf8))
        }
        for _ in 0..<2 {
            do { _ = try await repository.photos(for: identity, language: "uk"); XCTFail("Expected rate limit") }
            catch BackendHTTPError.http(status: 429, problem: _, retryAfter: _) { }
        }
        XCTAssertEqual(failures, 1)
        clock = clock.addingTimeInterval(31)
        do { _ = try await repository.photos(for: identity, language: "uk") } catch { }
        XCTAssertEqual(failures, 2)
        repository.invalidate()
    }

    func testKnownIdentityPayloadAndGlobalRateLimitProtectOtherKeys() async throws {
        let identity = PlaceEntityIdentity(entityID: entityID, wikidataID: "Q90")
        var known = query
        known.knownIdentity = identity
        var calls = 0
        EnrichmentTestProtocol.handler = { request, stub in
            calls += 1
            let body = try? JSONSerialization.jsonObject(with: EnrichmentTestProtocol.body(request)) as? [String: Any]
            XCTAssertEqual(body?["entityId"] as? String, identity.entityID.uuidString)
            let external = body?["knownIdentity"] as? [String: String]
            XCTAssertEqual(external?["provider"], "wikidata")
            XCTAssertEqual(external?["externalId"], "Q90")
            stub.finish(status: 429, headers: ["Content-Type": "application/problem+json", "Retry-After": "30"], data: Data(#"{"code":"rate_limit_exceeded"}"#.utf8))
        }
        let repository = repository()
        do { _ = try await repository.resolve(known); XCTFail("Expected 429") }
        catch BackendHTTPError.http(status: 429, problem: _, retryAfter: _) { }
        var other = query
        other.name = "Another place"
        do { _ = try await repository.resolve(other); XCTFail("Expected cooldown") }
        catch BackendHTTPError.http(status: 429, problem: _, retryAfter: _) { }
        XCTAssertEqual(calls, 1)
        repository.invalidate()
    }

    func testPhotoProviderRetryAfterIsNotShortenedToFiveMinutes() async throws {
        let identity = PlaceEntityIdentity(entityID: entityID, wikidataID: "Q90")
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: photosJSON(status: "temporarilyUnavailable", complete: false)) as? [String: Any])
        var section = try XCTUnwrap(root["photos"] as? [String: Any])
        section["retryAfterSeconds"] = 900
        root["photos"] = section
        let response = try JSONSerialization.data(withJSONObject: root)
        var calls = 0
        EnrichmentTestProtocol.handler = { _, stub in calls += 1; stub.finish(data: response) }
        var clock = start
        let repository = repository(now: { clock })
        _ = try await repository.photos(for: identity)
        clock = start.addingTimeInterval(301)
        _ = try await repository.photos(for: identity)
        XCTAssertEqual(calls, 1, "Temporary failure is a cooldown, not a missing-content cache entry")
        clock = start.addingTimeInterval(901)
        _ = try await repository.photos(for: identity)
        XCTAssertEqual(calls, 2)
        repository.invalidate()
    }

    func testDraftSavePrefetchIsIndependentAndDeletionCancelsWork() async throws {
        var pending: EnrichmentTestProtocol?
        var calls = 0
        let started = expectation(description: "Prefetch starts after commit")
        let stopped = expectation(description: "Deleted destination cancels prefetch")
        EnrichmentTestProtocol.handler = { _, stub in calls += 1; pending = stub; started.fulfill() }
        EnrichmentTestProtocol.onStop = { stopped.fulfill() }
        let enrichment = repository()
        let loader = ImageLoader()
        let prefetch = DestinationPhotoPrefetcher(repository: enrichment, loader: loader)
        let trips = SwiftDataTripRepository(container: try TripPersistence.makeContainer(inMemory: true))
        trips.destinationPhotos = prefetch
        var draft = TripPlan(name: "Experiment", destinations: [DestinationPlan(name: "Paris", coordinate: query.coordinate)])
        let editor = TripEditorViewModel(trip: draft, onSave: trips.save)
        await Task.yield()
        XCTAssertEqual(calls, 0)
        XCTAssertTrue(editor.save())
        await fulfillment(of: [started], timeout: 3)
        XCTAssertNotNil(pending)
        XCTAssertEqual(try trips.fetchTrips().count, 1, "Navigation and reads remain available while prefetch waits")
        try trips.save(draft)
        await Task.yield()
        XCTAssertEqual(calls, 1, "Repeated save does not duplicate the same destination job")
        draft.destinations = []
        try trips.save(draft)
        await fulfillment(of: [stopped], timeout: 3)
        XCTAssertEqual(calls, 1)
        prefetch.invalidate()
        enrichment.invalidate()
        loader.invalidate()
    }

    func testListLocalizationUsesOneBatchAndNeverResolveOrPhotos() async throws {
        var calls = 0
        EnrichmentTestProtocol.handler = { request, stub in
            calls += 1
            XCTAssertEqual(request.url?.path, "/api/v1/place-enrichment/names")
            stub.finish(data: Data(#"{"names":[{"index":0,"name":"Париж"}]}"#.utf8))
        }
        let repository = repository()
        let first = try await repository.localizedNames([query, query], language: "uk")
        let cached = try await repository.localizedNames([query, query], language: "uk")
        XCTAssertEqual(first[0], "Париж")
        XCTAssertEqual(cached, first)
        XCTAssertEqual(calls, 1)
        repository.invalidate()
    }

    func testPrimaryPhotoDoesNotSatisfyFullGalleryRequest() async throws {
        let photos = try photosJSON()
        var queries: [String] = []
        EnrichmentTestProtocol.handler = { request, stub in
            queries.append(request.url?.query ?? "")
            stub.finish(data: photos)
        }
        let identity = PlaceEntityIdentity(entityID: entityID, wikidataID: "Q90")
        let repository = repository()
        _ = try await repository.primaryPhoto(for: identity)
        _ = try await repository.photos(for: identity)
        _ = try await repository.primaryPhoto(for: identity)
        XCTAssertEqual(queries.count, 2)
        XCTAssertTrue(queries[0].contains("photoLimit=1"))
        XCTAssertFalse(queries[1].contains("photoLimit=1"))
        repository.invalidate()
    }

    func testCardModelActuallyRunsResolveThenPhotos() async throws {
        var routes: [String] = []
        let resolved = try resolutionJSON()
        let photos = try photosJSON()
        EnrichmentTestProtocol.handler = { request, stub in
            routes.append(request.url?.path ?? "")
            stub.finish(data: request.httpMethod == "POST" ? resolved : photos)
        }
        let repository = repository()
        let model = CardPhotoModel()
        await model.load(query, repository: repository)
        XCTAssertEqual(routes.count, 2)
        XCTAssertEqual(routes.first, "/api/v1/place-enrichment/resolve")
        XCTAssertNotNil(model.currentPhoto(for: query))
        var changed = query
        changed.name = "Another location"
        XCTAssertNil(model.currentPhoto(for: changed))
        repository.invalidate()
    }

    func testDestinationPhotoSurvivesScreenAndLanguageChangesWithoutResolvingAgain() async throws {
        var calls = 0
        let resolved = try resolutionJSON()
        let photos = try photosJSON()
        EnrichmentTestProtocol.handler = { request, stub in
            calls += 1
            stub.finish(data: request.httpMethod == "POST" ? resolved : photos)
        }
        let destination = DestinationPlan(name: "Paris", coordinate: query.coordinate)
        var request = try XCTUnwrap(PlaceEnrichmentQuery.destination(destination))
        let repository = repository()
        let details = CardPhotoModel()
        await details.load(request, repository: repository)
        request.language = "en"
        XCTAssertNotNil(repository.cachedPhotos(for: request)?.primary, "A newly inserted thumbnail immediately sees shared metadata")
        let destinationsList = CardPhotoModel()
        await destinationsList.load(request, repository: repository)
        let tripThumbnail = CardPhotoModel()
        await tripThumbnail.load(request, repository: repository)
        XCTAssertEqual(calls, 2, "Three surfaces share one resolve and one enrichment request")
        XCTAssertEqual(details.currentPhoto(for: try XCTUnwrap(.destination(destination)))?.id, tripThumbnail.currentPhoto(for: request)?.id)
        var edited = destination
        edited.coordinate = GeographicCoordinate(latitude: 49, longitude: 3)
        XCTAssertNil(repository.cachedPhotos(for: try XCTUnwrap(.destination(edited))), "Changed location cannot inherit an old identity")
        repository.invalidate()
        XCTAssertNil(repository.cachedPhotos(for: request))
    }

    func testConcurrentResolveCancellationAndInvalidation() async throws {
        var pending: EnrichmentTestProtocol?
        var calls = 0
        EnrichmentTestProtocol.handler = { _, stub in pending = stub; calls += 1 }
        let repository = repository()
        let query = query
        let first = Task { try await repository.resolve(query) }
        let second = Task { try await repository.resolve(query) }
        while pending == nil { await Task.yield() }
        first.cancel()
        do { _ = try await first.value; XCTFail("Expected cancellation") } catch is CancellationError { }
        pending?.finish(data: try resolutionJSON())
        guard case .resolved = try await second.value else { return XCTFail("Shared request was lost") }
        XCTAssertEqual(calls, 1)
        pending = nil
        let identity = PlaceEntityIdentity(entityID: entityID, wikidataID: "Q90")
        let load = Task { try await repository.photos(for: identity, language: "uk") }
        while pending == nil { await Task.yield() }
        repository.invalidate()
        do { _ = try await load.value; XCTFail("Invalidated session returned data") } catch is CancellationError { }
        do { _ = try await repository.resolve(query); XCTFail("Inactive repository reused cache") } catch is CancellationError { }
    }

    private func resolutionJSON(status: String = "resolved") throws -> Data {
        let candidate: [String: Any] = ["entityId": entityID.uuidString, "qid": "Q90", "name": "Paris", "kind": "city", "countryCode": "FR", "adminQids": [], "adminNames": []]
        var resolution: [String: Any] = ["status": status, "candidates": status == "notFound" ? [] : [candidate]]
        if status == "resolved" { resolution["entityId"] = entityID.uuidString }
        return try JSONSerialization.data(withJSONObject: ["resolution": resolution])
    }

    private func photosJSON(status: String = "available", complete: Bool = true, responseEntity: UUID? = nil, license: String = "CC BY-SA 4.0") throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var section: [String: Any] = ["status": status, "isComplete": complete, "additional": [], "fetchedAt": formatter.string(from: start), "expiresAt": formatter.string(from: start.addingTimeInterval(3600))]
        if status == "available" {
            section["primary"] = ["imageId": imageID.uuidString, "provider": "wikimediaCommons", "providerId": "M10", "originalUrl": "https://upload.wikimedia.org/original.jpg", "thumbnailUrl": "https://thumb.wikimedia.org/photo.jpg?width=960", "width": 1600, "height": 900, "author": "Example author", "license": license, "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/", "attribution": "Example author / CC BY-SA 4.0", "sourceUrl": "https://commons.wikimedia.org/wiki/File:Paris.jpg", "evidenceUrl": "https://en.wikipedia.org/wiki/Paris"]
        }
        return try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "entityId": (responseEntity ?? entityID).uuidString, "photos": section])
    }
}

// Mutable test state is MainActor-isolated; URLProtocol callbacks only enqueue work there.
final class EnrichmentTestProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var handler: ((URLRequest, EnrichmentTestProtocol) -> Void)?
    @MainActor static var onStop: (() -> Void)?
    @MainActor private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in Self.handler?(request, self) }
    }
    override func stopLoading() {
        Task { @MainActor in stopped = true; Self.onStop?() }
    }

    @MainActor
    func finish(status: Int = 200, headers: [String: String] = ["Content-Type": "application/json"], data: Data) {
        guard !stopped, let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    @MainActor
    static func body(_ request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}
