import XCTest
import Observation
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

    func testExistingDestinationsRestoreOnceWithoutSaveAndCancelAtSessionEnd() async throws {
        var calls = 0
        let started = expectation(description: "Existing destination restored")
        let stopped = expectation(description: "Session cancels restore")
        EnrichmentTestProtocol.handler = { request, _ in
            calls += 1
            let body = try? JSONSerialization.jsonObject(with: EnrichmentTestProtocol.body(request)) as? [String: Any]
            XCTAssertEqual(body?["language"] as? String, "uk")
            started.fulfill()
        }
        EnrichmentTestProtocol.onStop = { stopped.fulfill() }
        let repository = repository()
        let loader = ImageLoader()
        let prefetch = DestinationPhotoPrefetcher(repository: repository, loader: loader, language: { "uk-UA" })
        let trip = TripPlan(name: "Existing", destinations: [DestinationPlan(name: "Paris", coordinate: query.coordinate)])
        prefetch.restore([trip])
        await fulfillment(of: [started], timeout: 3)
        prefetch.restore([trip])
        prefetch.saved(trip)
        await Task.yield()
        XCTAssertEqual(calls, 1)
        prefetch.invalidate()
        await fulfillment(of: [stopped], timeout: 3)
        prefetch.restore([trip])
        repository.invalidate()
        loader.invalidate()
    }

    func testDestinationCachePublishesToReadersAlreadyOnScreen() async throws {
        let destination = DestinationPlan(name: "Paris", coordinate: query.coordinate)
        let request = try XCTUnwrap(PlaceEnrichmentQuery.destination(destination))
        guard var response = try JSONSerialization.jsonObject(with: resolutionJSON()) as? [String: Any] else { return XCTFail("Fixture") }
        response["enrichment"] = try JSONSerialization.jsonObject(with: photosJSON())
        response["localizedName"] = "Париж"
        let data = try JSONSerialization.data(withJSONObject: response)
        EnrichmentTestProtocol.handler = { _, stub in stub.finish(data: data) }
        let repository = repository()
        let updated = expectation(description: "Visible cache reader invalidated")
        withObservationTracking {
            XCTAssertNil(repository.cachedPhotos(for: request))
            XCTAssertNil(repository.cachedName(for: .destinationName(destination), language: request.language))
        } onChange: { updated.fulfill() }
        _ = try await repository.details(for: request)
        await fulfillment(of: [updated], timeout: 1)
        XCTAssertNotNil(repository.cachedPhotos(for: request)?.primary)
        XCTAssertEqual(repository.cachedName(for: .destinationName(destination), language: request.language), "Париж")
        repository.invalidate()
    }

    func testListLocalizationUsesOnlyCache() async throws {
        var calls = 0
        EnrichmentTestProtocol.handler = { request, stub in
            calls += 1
            XCTAssertEqual(request.url?.path, "/api/v1/place-enrichment/names")
            stub.finish(data: Data(#"{"names":[{"index":0,"name":"Париж"}]}"#.utf8))
        }
        let repository = repository()
        let first = try await repository.localizedNames([query, query], language: "uk")
        let cached = try await repository.localizedNames([query, query], language: "uk")
        XCTAssertNil(first[0])
        XCTAssertEqual(cached, first)
        XCTAssertEqual(calls, 0)
        repository.invalidate()
    }

    func testCombinedRequestIsDeduplicatedAndReusedByCardsAndNames() async throws {
        var calls = 0
        guard var response = try JSONSerialization.jsonObject(with: resolutionJSON()) as? [String: Any] else { return XCTFail("Invalid fixture") }
        response["enrichment"] = try JSONSerialization.jsonObject(with: photosJSON())
        response["localizedName"] = "Париж"
        let data = try JSONSerialization.data(withJSONObject: response)
        EnrichmentTestProtocol.handler = { request, stub in
            calls += 1
            XCTAssertEqual(request.url?.path, "/api/v1/place-enrichment/enrich")
            stub.finish(data: data)
        }
        let repository = repository()
        async let first = repository.details(for: query)
        async let second = repository.details(for: query)
        let values = try await (first, second)
        XCTAssertNotNil(values.0?.photos.primary)
        XCTAssertEqual(values.1?.localizedName, "Париж")
        _ = try await repository.details(for: query)
        XCTAssertNotNil(repository.cachedPhotos(for: query)?.primary)
        let names = try await repository.localizedNames([query], language: query.language)
        XCTAssertEqual(names[0], "Париж")
        XCTAssertEqual(calls, 1)
        repository.invalidate()
    }

    func testDestinationPhotoSurvivesScreenAndLanguageChangesWithoutResolvingAgain() async throws {
        var calls = 0
        guard var combined = try JSONSerialization.jsonObject(with: resolutionJSON()) as? [String: Any] else { return XCTFail("Fixture") }
        combined["enrichment"] = try JSONSerialization.jsonObject(with: photosJSON())
        let data = try JSONSerialization.data(withJSONObject: combined)
        EnrichmentTestProtocol.handler = { request, stub in
            calls += 1
            stub.finish(data: data)
        }
        let destination = DestinationPlan(name: "Paris", coordinate: query.coordinate)
        var request = try XCTUnwrap(PlaceEnrichmentQuery.destination(destination))
        let repository = repository()
        _ = try await repository.details(for: request)
        let initialPhoto = repository.cachedPhotos(for: request)?.primary
        request.language = "en"
        XCTAssertNotNil(repository.cachedPhotos(for: request)?.primary, "A newly inserted thumbnail immediately sees shared metadata")
        let reusedPhoto = repository.cachedPhotos(for: request)?.primary
        XCTAssertEqual(calls, 1, "Three surfaces share one combined request")
        XCTAssertEqual(initialPhoto?.id, reusedPhoto?.id)
        var edited = destination
        edited.coordinate = GeographicCoordinate(latitude: 49, longitude: 3)
        XCTAssertNil(repository.cachedPhotos(for: try XCTUnwrap(.destination(edited))), "Changed location cannot inherit an old identity")
        repository.invalidate()
        XCTAssertNil(repository.cachedPhotos(for: request))
    }

    func testTemporaryHTTPFailureHonorsCooldownAndDoesNotCacheMissing() async throws {
        var calls = 0
        EnrichmentTestProtocol.handler = { _, stub in
            calls += 1
            stub.finish(status: 429, headers: ["Retry-After": "30"], data: Data())
        }
        let repository = repository()
        for _ in 0..<2 {
            do { _ = try await repository.details(for: query); XCTFail("Expected temporary failure") }
            catch { XCTAssertTrue(error is BackendHTTPError) }
        }
        XCTAssertEqual(calls, 1)
        XCTAssertNil(repository.cachedPhotos(for: query))
        repository.invalidate()
    }

    func testPartialResultPreservesDescriptionWithoutPhoto() async throws {
        guard var response = try JSONSerialization.jsonObject(with: resolutionJSON()) as? [String: Any] else { return XCTFail("Fixture") }
        response["enrichment"] = try JSONSerialization.jsonObject(with: photosJSON(status: "temporarilyUnavailable", complete: false))
        response["description"] = ["description": "A city", "url": "https://en.wikipedia.org/wiki/Paris", "language": "en"]
        let data = try JSONSerialization.data(withJSONObject: response)
        EnrichmentTestProtocol.handler = { _, stub in stub.finish(data: data) }
        let repository = repository()
        let result = try await repository.details(for: query)
        XCTAssertNil(result?.photos.primary)
        XCTAssertEqual(result?.photos.status, .temporarilyUnavailable)
        XCTAssertEqual(result?.description, "A city")
        repository.invalidate()
    }

    func testMalformedCombinedResponseIsNotCached() async throws {
        var calls = 0
        EnrichmentTestProtocol.handler = { _, stub in calls += 1; stub.finish(data: Data("{}".utf8)) }
        let repository = repository()
        for _ in 0..<2 {
            do { _ = try await repository.details(for: query); XCTFail("Expected validation failure") } catch { }
        }
        XCTAssertEqual(calls, 2)
        XCTAssertNil(repository.cachedPhotos(for: query))
        repository.invalidate()
    }

    func testLegacyPlaceAmbiguousIsNotCachedButNotFoundIsCached() async throws {
        var calls = 0
        let ambiguous = try resolutionJSON(status: "ambiguous")
        EnrichmentTestProtocol.handler = { _, stub in calls += 1; stub.finish(data: ambiguous) }
        let repository = repository()
        var request = query
        request.kind = .place
        _ = try await repository.details(for: request)
        _ = try await repository.details(for: request)
        XCTAssertEqual(calls, 2)
        let missing = try resolutionJSON(status: "notFound")
        EnrichmentTestProtocol.handler = { _, stub in calls += 1; stub.finish(data: missing) }
        _ = try await repository.details(for: request)
        _ = try await repository.details(for: request)
        XCTAssertEqual(calls, 3)
        repository.invalidate()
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
