@testable import SmartTrip
import UIKit
import XCTest

@MainActor
final class ImageLoaderTests: XCTestCase {
    override func tearDown() {
        EnrichmentTestProtocol.handler = nil
        EnrichmentTestProtocol.onStop = nil
        super.tearDown()
    }

    private func loader() -> ImageLoader {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EnrichmentTestProtocol.self]
        configuration.urlCache = nil
        configuration.httpAdditionalHeaders = [
            "Authorization": "must-not-be-forwarded",
            "Cookie": "must-not-be-forwarded",
        ]
        return ImageLoader(sessionConfiguration: configuration)
    }

    private func jpeg() throws -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 800))
        let image = renderer.image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1600, height: 800))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: 0.8))
    }

    func testDownsamplingMemoryCacheAndCredentialIsolation() async throws {
        let bytes = try jpeg()
        var calls = 0
        EnrichmentTestProtocol.handler = { request, stub in
            calls += 1
            XCTAssertTrue(request.value(forHTTPHeaderField: "User-Agent")?.contains("SmartTrip/") == true)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Proxy-Authorization"))
            XCTAssertEqual(request.cachePolicy, .useProtocolCachePolicy)
            stub.finish(headers: ["Content-Type": "image/jpeg", "Cache-Control": "public, max-age=3600"], data: bytes)
        }
        let loader = loader()
        defer { loader.invalidate() }
        let url = try XCTUnwrap(URL(string: "https://thumb.wikimedia.org/photo.jpg"))
        let image = try await loader.image(at: url, size: CGSize(width: 80, height: 40), scale: 2)
        XCTAssertEqual(image.cgImage?.width, 160)
        XCTAssertEqual(image.cgImage?.height, 80)
        XCTAssertEqual(image.scale, 2)
        var photo = try photo()
        photo = PlacePhoto(
            id: photo.id,
            providerID: photo.providerID,
            originalURL: photo.originalURL,
            thumbnailURL: url,
            width: photo.width,
            height: photo.height,
            author: photo.author,
            authorURL: photo.authorURL,
            license: photo.license,
            licenseURL: photo.licenseURL,
            attribution: photo.attribution,
            sourceURL: photo.sourceURL,
            evidenceURL: photo.evidenceURL,
            altText: nil,
        )
        XCTAssertNotNil(loader.cachedImage(for: photo, size: CGSize(width: 80, height: 40), scale: 2))
        _ = try await loader.image(at: url, size: CGSize(width: 80, height: 40), scale: 2)
        XCTAssertEqual(calls, 1)
    }

    func testAspectFillRetainsEnoughPixelsForBothDisplayDimensions() async throws {
        let data = try jpeg()
        EnrichmentTestProtocol.handler = { _, stub in
            stub.finish(headers: ["Content-Type": "image/jpeg"], data: data)
        }
        let loader = loader()
        defer { loader.invalidate() }
        let url = try XCTUnwrap(URL(string: "https://thumb.wikimedia.org/photo.jpg"))
        let image = try await loader.image(at: url, size: CGSize(width: 80, height: 80), scale: 1)
        XCTAssertEqual(image.cgImage?.width, 160)
        XCTAssertEqual(image.cgImage?.height, 80)
    }

    func testNoStoreAndNoCacheDoNotPopulateDecodedCache() async throws {
        let bytes = try jpeg()
        let url = try XCTUnwrap(URL(string: "https://thumb.wikimedia.org/photo.jpg"))
        for directive in ["no-store", "no-cache", "public, max-age=0"] {
            var calls = 0
            EnrichmentTestProtocol.handler = { _, stub in
                calls += 1
                stub.finish(headers: ["Content-Type": "image/jpeg", "Cache-Control": directive], data: bytes)
            }
            let loader = loader()
            _ = try await loader.image(at: url, size: CGSize(width: 40, height: 20), scale: 1)
            _ = try await loader.image(at: url, size: CGSize(width: 40, height: 20), scale: 1)
            XCTAssertEqual(calls, 2, directive)
            loader.invalidate()
        }
    }

    func testDifferentSizesShareDownloadAndOneCancelledWaiterDoesNotCancelOthers() async throws {
        var pending: EnrichmentTestProtocol?
        var calls = 0
        EnrichmentTestProtocol.handler = { _, stub in calls += 1; pending = stub }
        let loader = loader()
        defer { loader.invalidate() }
        let url = try XCTUnwrap(URL(string: "https://thumb.wikimedia.org/photo.jpg"))
        let first = Task { try await loader.image(at: url, size: CGSize(width: 40, height: 20), scale: 1) }
        let second = Task { try await loader.image(at: url, size: CGSize(width: 40, height: 20), scale: 1) }
        let third = Task { try await loader.image(at: url, size: CGSize(width: 80, height: 40), scale: 1) }
        while pending == nil {
            await Task.yield()
        }
        first.cancel()
        do { _ = try await first.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        try pending?.finish(headers: ["Content-Type": "image/jpeg", "Cache-Control": "max-age=3600"], data: jpeg())
        let small = try await second.value
        let large = try await third.value
        XCTAssertEqual(small.cgImage?.width, 40)
        XCTAssertEqual(large.cgImage?.width, 80)
        XCTAssertEqual(calls, 1)
    }

    func testLastWaiterCancellationStopsDownloadAndInvalidationRejectsCache() async throws {
        let started = expectation(description: "Started")
        let stopped = expectation(description: "Stopped")
        EnrichmentTestProtocol.handler = { _, _ in started.fulfill() }
        EnrichmentTestProtocol.onStop = { stopped.fulfill() }
        let loader = loader()
        let url = try XCTUnwrap(URL(string: "https://thumb.wikimedia.org/photo.jpg"))
        let task = Task { try await loader.image(at: url, size: CGSize(width: 40, height: 20), scale: 1) }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        await fulfillment(of: [stopped], timeout: 3)
        loader.invalidate()
        do {
            _ = try await loader
                .image(
                    at: url,
                    size: CGSize(width: 40, height: 20),
                    scale: 1,
                ); XCTFail("Invalidated loader accepted request")
        } catch is CancellationError {}
    }

    func testThumbnailFallbackAndHTTPFailureDoNotCauseRetryStorms() async throws {
        let bytes = try jpeg()
        let photo = try photo()
        var calls = 0
        EnrichmentTestProtocol.handler = { request, stub in
            calls += 1
            if request.url == photo.thumbnailURL {
                stub.finish(status: 404, data: Data())
            } else {
                stub.finish(headers: ["Content-Type": "image/jpeg"], data: bytes)
            }
        }
        let loader = loader()
        _ = try await loader.image(for: photo, size: CGSize(width: 40, height: 20), scale: 1)
        XCTAssertEqual(calls, 2)
        loader.invalidate()
        calls = 0
        EnrichmentTestProtocol.handler = { _, stub in calls += 1; stub.finish(
            status: 429,
            headers: ["Retry-After": "30"],
            data: Data(),
        ) }
        let failedLoader = self.loader()
        defer { failedLoader.invalidate() }
        do {
            _ = try await failedLoader
                .image(for: photo, size: CGSize(width: 40, height: 20), scale: 1); XCTFail("Expected 429")
        } catch ImageLoader.Failure.rateLimited(429, _) {}
        do {
            _ = try await failedLoader
                .image(for: photo, size: CGSize(width: 20, height: 20), scale: 1); XCTFail("Expected cooldown")
        } catch ImageLoader.Failure.rateLimited(429, _) {}
        XCTAssertEqual(calls, 1, "Retry-After suppresses repeated downloads, including other display sizes")
    }

    func testUnsafeURLsInvalidImagesAndOversizedResponsesAreRejected() async throws {
        let loader = loader()
        defer { loader.invalidate() }
        for value in [
            "https://backend.example/private",
            "http://upload.wikimedia.org/image.jpg",
            "https://token@upload.wikimedia.org/image.jpg",
        ] {
            let url = try XCTUnwrap(URL(string: value))
            do {
                _ = try await loader
                    .image(at: url, size: CGSize(width: 40, height: 20), scale: 1); XCTFail("Unsafe URL accepted")
            } catch ImageLoader.Failure.unsupportedURL {}
        }
        let url = try XCTUnwrap(URL(string: "https://thumb.wikimedia.org/photo.jpg"))
        EnrichmentTestProtocol.handler = { _, stub in stub.finish(
            headers: ["Content-Type": "image/jpeg"],
            data: Data("invalid".utf8),
        ) }
        do {
            _ = try await loader
                .image(at: url, size: CGSize(width: 40, height: 20), scale: 1); XCTFail("Invalid image accepted")
        } catch ImageLoader.Failure.invalidImage {}
        EnrichmentTestProtocol.handler = { _, stub in stub.finish(
            headers: ["Content-Type": "image/jpeg", "Content-Length": "50000000"],
            data: Data(),
        ) }
        do {
            _ = try await loader
                .image(at: url, size: CGSize(width: 40, height: 20), scale: 1); XCTFail("Large response accepted")
        } catch ImageLoader.Failure.tooLarge {}
    }

    private func photo() throws -> PlacePhoto {
        try PlacePhoto(
            id: UUID(),
            providerID: "M10",
            originalURL: XCTUnwrap(URL(string: "https://upload.wikimedia.org/original.jpg")),
            thumbnailURL: XCTUnwrap(URL(string: "https://thumb.wikimedia.org/photo.jpg")),
            width: 1600,
            height: 800,
            author: "Example",
            authorURL: nil,
            license: "CC0",
            licenseURL: XCTUnwrap(URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")),
            attribution: "Example / CC0",
            sourceURL: XCTUnwrap(URL(string: "https://commons.wikimedia.org/wiki/File:Photo.jpg")),
            evidenceURL: XCTUnwrap(URL(string: "https://www.wikidata.org/wiki/Q90")),
            altText: nil,
        )
    }
}
