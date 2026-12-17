import Observation
@testable import SmartTrip
import SwiftData
import UIKit
import XCTest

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
        let client = BackendHTTPClient(
            configuration: BackendConfiguration(baseURL: "https://backend.example"),
            session: URLSession(configuration: configuration),
            bearerToken: { "backend-token" },
        )
        return BackendPlaceEnrichmentRepository(client: client, now: now ?? { self.start })
    }

    private var query: PlaceEnrichmentQuery {
        PlaceEnrichmentQuery(
            name: "Paris",
            kind: .city,
            coordinate: GeographicCoordinate(latitude: 48.8566, longitude: 2.3522),
            countryCode: "FR",
        )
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
        let trips = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        trips.destinationPhotos = prefetch
        var draft = TripPlan(
            name: "Experiment",
            destinations: [DestinationPlan(name: "Paris", coordinate: query.coordinate)],
        )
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

    func testExistingDestinationsRestoreOnceWithoutSaveAndCancelAtSessionEnd() async {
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
        let trip = TripPlan(
            name: "Existing",
            destinations: [DestinationPlan(name: "Paris", coordinate: query.coordinate)],
        )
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
        guard var response = try JSONSerialization.jsonObject(with: resolutionJSON()) as? [String: Any]
        else {
            return XCTFail("Fixture")
        }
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
        guard var response = try JSONSerialization.jsonObject(with: resolutionJSON()) as? [String: Any]
        else {
            return XCTFail("Invalid fixture")
        }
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
        guard var combined = try JSONSerialization.jsonObject(with: resolutionJSON()) as? [String: Any]
        else {
            return XCTFail("Fixture")
        }
        combined["enrichment"] = try JSONSerialization.jsonObject(with: photosJSON())
        let data = try JSONSerialization.data(withJSONObject: combined)
        EnrichmentTestProtocol.handler = { _, stub in
            calls += 1
            stub.finish(data: data)
        }
        let destination = DestinationPlan(name: "Paris", coordinate: query.coordinate)
        var request = try XCTUnwrap(PlaceEnrichmentQuery.destination(destination))
        let repository = repository()
        _ = try await repository.details(for: request)
        let initialPhoto = repository.cachedPhotos(for: request)?.primary
        request.language = "en"
        XCTAssertNotNil(
            repository.cachedPhotos(for: request)?.primary,
            "A newly inserted thumbnail immediately sees shared metadata",
        )
        let reusedPhoto = repository.cachedPhotos(for: request)?.primary
        XCTAssertEqual(calls, 1, "Three surfaces share one combined request")
        XCTAssertEqual(initialPhoto?.id, reusedPhoto?.id)
        var edited = destination
        edited.coordinate = GeographicCoordinate(latitude: 49, longitude: 3)
        XCTAssertNil(
            try repository.cachedPhotos(for: XCTUnwrap(.destination(edited))),
            "Changed location cannot inherit an old identity",
        )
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
        for _ in 0 ..< 2 {
            do { _ = try await repository.details(for: query); XCTFail("Expected temporary failure") }
            catch { XCTAssertTrue(error is BackendHTTPError) }
        }
        XCTAssertEqual(calls, 1)
        XCTAssertNil(repository.cachedPhotos(for: query))
        repository.invalidate()
    }

    func testPartialResultPreservesDescriptionWithoutPhoto() async throws {
        guard var response = try JSONSerialization.jsonObject(with: resolutionJSON()) as? [String: Any]
        else {
            return XCTFail("Fixture")
        }
        response["enrichment"] = try JSONSerialization.jsonObject(with: photosJSON(
            status: "temporarilyUnavailable",
            complete: false,
        ))
        response["description"] = [
            "description": "A city",
            "url": "https://en.wikipedia.org/wiki/Paris",
            "language": "en",
        ]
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
        for _ in 0 ..< 2 {
            do { _ = try await repository.details(for: query); XCTFail("Expected validation failure") } catch {}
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

    func testCreateAndEditSharePostCommitPrefetchAndOnlyReloadChangedLocations() async throws {
        let londonID = UUID()
        let rotterdamID = UUID()
        let paris = try combinedJSON(entity: entityID, name: "Париж")
        let london = try combinedJSON(entity: londonID, name: "Лондон")
        let rotterdam = try combinedJSON(entity: rotterdamID, name: "Роттердам")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        let imageData = try XCTUnwrap(image.pngData())
        var requests: [String] = []
        var pendingLondon: EnrichmentTestProtocol?
        let parisStarted = expectation(description: "Create commit starts enrichment")
        let londonStarted = expectation(description: "Destination edit starts enrichment")
        let rotterdamStarted = expectation(description: "Trip edit adds only the new destination")
        EnrichmentTestProtocol.handler = { request, stub in
            guard request.url?.host == "backend.example" else {
                stub.finish(headers: ["Content-Type": "image/png", "Cache-Control": "max-age=3600"], data: imageData)
                return
            }
            let body = try? JSONSerialization.jsonObject(with: EnrichmentTestProtocol.body(request)) as? [String: Any]
            let name = body?["name"] as? String ?? ""
            requests.append(name)
            switch name {
            case "paris": stub.finish(data: paris); parisStarted.fulfill()
            case "london": pendingLondon = stub; londonStarted.fulfill()
            case "rotterdam": stub.finish(data: rotterdam); rotterdamStarted.fulfill()
            default: XCTFail("Unexpected enrichment")
            }
        }
        let enrichment = repository()
        let imageConfiguration = URLSessionConfiguration.ephemeral
        imageConfiguration.protocolClasses = [EnrichmentTestProtocol.self]
        let loader = ImageLoader(sessionConfiguration: imageConfiguration)
        let prefetch = DestinationPhotoPrefetcher(repository: enrichment, loader: loader, language: { "uk" })
        let trips = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        trips.destinationPhotos = prefetch
        let destination = DestinationPlan(name: "Paris", coordinate: query.coordinate)
        let trip = TripPlan(name: "Edit flow", destinations: [destination])
        let create = TripEditorViewModel(trip: trip, onSave: trips.save)
        XCTAssertTrue(create.save())
        await fulfillment(of: [parisStarted], timeout: 3)
        let originalQuery = PlaceEnrichmentQuery.destinationName(destination)
        let metadata = try await enrichment.details(for: originalQuery)
        let photo = try XCTUnwrap(metadata?.photos.primary)
        _ = try await loader.image(for: photo, size: CGSize(width: 300, height: 220), scale: 2)
        XCTAssertEqual(enrichment.cachedName(for: originalQuery, language: "uk"), "Париж")
        var invalid = trip
        invalid.name = ""
        invalid.destinations[0].name = "London"
        XCTAssertThrowsError(try trips.save(invalid))
        XCTAssertEqual(enrichment.cachedPhotos(for: originalQuery)?.primary?.id, photo.id)
        let edit = TripEditorViewModel(trip: trip, onSave: trips.save)
        edit.draft.name = "Other fields"
        edit.draft.travelersCount += 1
        edit.draft.destinations[0].arrivalDate = Date().addingTimeInterval(86400)
        edit.draft.destinations[0].coverAssetName = "manual"
        XCTAssertTrue(edit.save())
        XCTAssertEqual(requests, ["paris"])
        let destinationEdit = try DestinationsViewModel(
            trip: XCTUnwrap(trips.fetchTrip(id: trip.id)),
            onSave: trips.save,
        )
        var changed = destinationEdit.trip.destinations[0]
        changed.name = "London"
        changed.coordinate = GeographicCoordinate(latitude: 51.5072, longitude: -0.1275)
        try destinationEdit.saveDestination(changed)
        let changedQuery = PlaceEnrichmentQuery.destinationName(changed)
        XCTAssertNil(enrichment.cachedPhotos(for: originalQuery))
        XCTAssertNil(enrichment.cachedName(for: originalQuery, language: "uk"))
        XCTAssertNil(enrichment.cachedPhotos(for: changedQuery))
        await fulfillment(of: [londonStarted], timeout: 3)
        let names = GeographicNamesModel()
        await names.load([changedQuery], language: "uk", repository: enrichment)
        let updated = expectation(description: "Visible name reacts to cache population")
        withObservationTracking { _ = names.name(changedQuery) } onChange: { updated.fulfill() }
        pendingLondon?.finish(data: london)
        _ = try await enrichment.details(for: changedQuery)
        await fulfillment(of: [updated], timeout: 3)
        XCTAssertEqual(names.name(changedQuery), "Лондон")
        XCTAssertEqual(enrichment.cachedPhotos(for: changedQuery)?.entityID, londonID)
        XCTAssertEqual(try trips.fetchTrip(id: trip.id)?.destinations[0].coordinate, changed.coordinate)
        let addInEdit = TripEditorViewModel(trip: destinationEdit.trip, onSave: trips.save)
        let added = DestinationPlan(
            name: "Rotterdam",
            coverAssetName: "manual",
            coordinate: GeographicCoordinate(latitude: 51.92, longitude: 4.48),
        )
        try addInEdit.updateDestination(added)
        XCTAssertTrue(addInEdit.save())
        await fulfillment(of: [rotterdamStarted], timeout: 3)
        _ = try await enrichment.details(for: .destinationName(added))
        XCTAssertEqual(requests, ["paris", "london", "rotterdam"])
        trips.invalidate()
        enrichment.invalidate()
        loader.invalidate()
    }

    func testUnchangedStoredDestinationDoesNotFetchAndMissingCoordinatesCancelOldWork() async throws {
        var calls = 0
        let started = expectation(description: "Changed location fetch starts")
        let stopped = expectation(description: "Invalid replacement cancels old work")
        EnrichmentTestProtocol.handler = { _, _ in calls += 1; started.fulfill() }
        EnrichmentTestProtocol.onStop = { stopped.fulfill() }
        let trips = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        var trip = TripPlan(
            name: "Existing",
            destinations: [DestinationPlan(name: "Paris", coordinate: query.coordinate)],
        )
        try trips.save(trip)
        let enrichment = repository()
        let loader = ImageLoader()
        let prefetch = DestinationPhotoPrefetcher(repository: enrichment, loader: loader)
        trips.destinationPhotos = prefetch
        trip.name = "Only trip name"
        try trips.save(trip)
        await Task.yield()
        XCTAssertEqual(calls, 0, "Stored previous location is compared even without session restore")
        trip.destinations[0].name = "London"
        trip.destinations[0].coordinate = GeographicCoordinate(latitude: 51.5072, longitude: -0.1275)
        try trips.save(trip)
        await fulfillment(of: [started], timeout: 3)
        trip.destinations[0].coordinate = nil
        try trips.save(trip)
        await fulfillment(of: [stopped], timeout: 3)
        XCTAssertEqual(calls, 1)
        XCTAssertNil(enrichment.cachedPhotos(for: .destinationName(trip.destinations[0])))
        trips.invalidate()
        enrichment.invalidate()
        loader.invalidate()
    }

    func testLateLocationResponseCannotRestoreOldAssociation() async throws {
        let newID = UUID()
        let oldData = try combinedJSON(entity: entityID, name: "Париж")
        let newData = try combinedJSON(entity: newID, name: "Лондон")
        var oldStub: EnrichmentTestProtocol?
        let oldStarted = expectation(description: "Old location pending")
        EnrichmentTestProtocol.handler = { request, stub in
            let body = try? JSONSerialization.jsonObject(with: EnrichmentTestProtocol.body(request)) as? [String: Any]
            if body?["name"] as? String == "paris" {
                oldStub = stub; oldStarted.fulfill()
            } else {
                stub.finish(data: newData)
            }
        }
        let repository = repository()
        let destination = DestinationPlan(name: "Paris", coordinate: query.coordinate)
        let old = PlaceEnrichmentQuery.destinationName(destination)
        let oldTask = Task { try await repository.details(for: old) }
        await fulfillment(of: [oldStarted], timeout: 3)
        repository.resetAssociation(for: .destination(destination.id))
        var changed = destination
        changed.name = "London"
        changed.coordinate = GeographicCoordinate(latitude: 51.5072, longitude: -0.1275)
        let current = PlaceEnrichmentQuery.destinationName(changed)
        _ = try await repository.details(for: current)
        oldStub?.finish(data: oldData)
        do { _ = try await oldTask.value; XCTFail("Stale caller must be discarded") } catch is CancellationError {}
        XCTAssertEqual(repository.cachedName(for: current, language: "uk"), "Лондон")
        XCTAssertEqual(repository.cachedPhotos(for: current)?.entityID, newID)
        XCTAssertNil(repository.cachedName(for: old, language: "uk"))
        XCTAssertNil(repository.cachedPhotos(for: old))
        repository.invalidate()
    }

    private func combinedJSON(entity: UUID, name: String) throws -> Data {
        var response: [String: Any] = ["resolution": [
            "status": "resolved",
            "entityId": entity.uuidString,
            "candidates": [[
                "entityId": entity.uuidString,
                "qid": "Q90",
                "name": name,
                "kind": "city",
                "adminQids": [],
                "adminNames": [],
            ]],
        ], "localizedName": name]
        response["enrichment"] = try JSONSerialization.jsonObject(with: photosJSON(responseEntity: entity))
        return try JSONSerialization.data(withJSONObject: response)
    }

    func testDisplayLanguageSwitchReusesIdentityAndKeepsBothLanguageCaches() async throws {
        let repository = repository()
        var request = query
        request.reference = .destination(UUID())
        var calls = 0
        let resolution = try JSONSerialization.jsonObject(with: resolutionJSON()) as? [String: Any]
        let photos = try JSONSerialization.jsonObject(with: photosJSON())
        EnrichmentTestProtocol.handler = { incoming, stub in
            calls += 1
            let body = try? JSONSerialization.jsonObject(with: EnrichmentTestProtocol.body(incoming)) as? [String: Any]
            let language = body?["language"] as? String
            XCTAssertNil(body?["identificationLanguage"], "Display language must not become identification language")
            XCTAssertEqual(body?["name"] as? String, "paris")
            if calls == 2 {
                XCTAssertEqual(body?["entityId"] as? String, self.entityID.uuidString)
            }
            var response = resolution ?? [:]
            response["enrichment"] = photos
            response["localizedName"] = language == "uk" ? "Париж" : "Paris"
            response["description"] = [
                "description": language == "uk" ? "Столиця Франції" : "Capital of France",
                "url": "https://\(language ?? "en").wikipedia.org/wiki/Paris",
                "language": language ?? "en",
            ]
            do { try stub.finish(data: JSONSerialization.data(withJSONObject: response)) }
            catch { XCTFail("Invalid fixture: \(error)") }
        }
        request.language = "uk"
        let ukrainian = try await repository.details(for: request)
        request.language = "en"
        let english = try await repository.details(for: request)
        request.language = "uk"
        let cached = try await repository.details(for: request)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(ukrainian?.localizedName, "Париж")
        XCTAssertEqual(english?.localizedName, "Paris")
        XCTAssertEqual(cached?.description, "Столиця Франції")
        XCTAssertEqual(repository.cachedName(for: request, language: "en"), "Paris")
        XCTAssertEqual(repository.cachedName(for: request, language: "uk"), "Париж")
        XCTAssertEqual(ukrainian?.identity, english?.identity)
        repository.invalidate()
    }

    private func resolutionJSON(status: String = "resolved") throws -> Data {
        let candidate: [String: Any] = [
            "entityId": entityID.uuidString,
            "qid": "Q90",
            "name": "Paris",
            "kind": "city",
            "countryCode": "FR",
            "adminQids": [],
            "adminNames": [],
        ]
        var resolution: [String: Any] = ["status": status, "candidates": status == "notFound" ? [] : [candidate]]
        if status == "resolved" {
            resolution["entityId"] = entityID.uuidString
        }
        return try JSONSerialization.data(withJSONObject: ["resolution": resolution])
    }

    private func photosJSON(
        status: String = "available",
        complete: Bool = true,
        responseEntity: UUID? = nil,
        license: String = "CC BY-SA 4.0",
    ) throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var section: [String: Any] = [
            "status": status,
            "isComplete": complete,
            "additional": [],
            "fetchedAt": formatter.string(from: start),
            "expiresAt": formatter.string(from: start.addingTimeInterval(3600)),
        ]
        if status == "available" {
            section["primary"] = [
                "imageId": imageID.uuidString,
                "provider": "wikimediaCommons",
                "providerId": "M10",
                "originalUrl": "https://upload.wikimedia.org/original.jpg",
                "thumbnailUrl": "https://thumb.wikimedia.org/photo.jpg?width=960",
                "width": 1600,
                "height": 900,
                "author": "Example author",
                "license": license,
                "licenseUrl": "https://creativecommons.org/licenses/by-sa/4.0/",
                "attribution": "Example author / CC BY-SA 4.0",
                "sourceUrl": "https://commons.wikimedia.org/wiki/File:Paris.jpg",
                "evidenceUrl": "https://en.wikipedia.org/wiki/Paris",
            ]
        }
        return try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1,
            "entityId": (responseEntity ?? entityID).uuidString,
            "photos": section,
        ])
    }
}

/// Mutable test state is MainActor-isolated; URLProtocol callbacks only enqueue work there.
final class EnrichmentTestProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var handler: ((URLRequest, EnrichmentTestProtocol) -> Void)?
    @MainActor static var onStop: (() -> Void)?
    @MainActor private var stopped = false

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in Self.handler?(request, self) }
    }

    override func stopLoading() {
        Task { @MainActor in stopped = true; Self.onStop?() }
    }

    @MainActor
    func finish(status: Int = 200, headers: [String: String] = ["Content-Type": "application/json"], data: Data) {
        guard !stopped, let url = request.url, let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: nil,
            headerFields: headers,
        ) else {
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    @MainActor
    static func body(_ request: URLRequest) -> Data {
        if let data = request.httpBody {
            return data
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else {
                break
            }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}
