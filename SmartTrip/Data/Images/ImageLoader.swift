import Foundation
import ImageIO
import UIKit

@MainActor
final class ImageLoader {
    enum Failure: Error {
        case rateLimited(Int, Date)
        case invalidSize
        case unsupportedURL
        case http(Int)
        case invalidResponse
        case tooLarge
        case invalidImage
    }

    private struct Key: Hashable {
        let url: URL
        let width: Int
        let height: Int
    }

    /// CGImage is immutable; only its reference crosses the ImageIO worker boundary.
    private struct Decoded: @unchecked Sendable {
        let image: CGImage
        let expiresAt: Date?
    }

    private struct Downloaded: Sendable {
        let data: Data
        let expiresAt: Date?
    }

    private final class Entry: NSObject {
        let decoded: Decoded
        init(_ decoded: Decoded) { self.decoded = decoded }
    }

    private let session: URLSession
    private let delegate = ImageRequestDelegate()
    private let decodedCache = NSCache<NSString, Entry>()
    private let downloads = SharedAsyncRequestPool<URL, Downloaded>(concurrency: 4)
    private let images = SharedAsyncRequestPool<Key, Decoded>(concurrency: 4)
    private let now: @Sendable () -> Date
    private var isActive = true
    private var cooldowns: [String: (status: Int, until: Date)] = [:]

    init(sessionConfiguration: URLSessionConfiguration? = nil, now: @escaping @Sendable () -> Date = Date.init) {
        let configuration = sessionConfiguration ?? .default
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        configuration.httpAdditionalHeaders = [
            "Accept": "image/jpeg,image/png,image/webp",
            "User-Agent": "SmartTrip/\(version) (iOS; Wikimedia Commons images)",
        ]
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .useProtocolCachePolicy
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        if sessionConfiguration == nil {
            configuration.urlCache = URLCache(
                memoryCapacity: 16 * 1024 * 1024,
                diskCapacity: 80 * 1024 * 1024,
                diskPath: "SmartTripCommonsImages",
            )
        }
        session = URLSession(configuration: configuration)
        self.now = now
        decodedCache.totalCostLimit = 32 * 1024 * 1024
        decodedCache.countLimit = 128
    }

    func cachedImage(for photo: PlacePhoto, size: CGSize, scale: CGFloat) -> UIImage? {
        guard isActive, size.width.isFinite, size.height.isFinite, scale.isFinite,
              size.width > 0, size.height > 0, scale > 0, scale <= 4
        else {
            return nil
        }
        for url in [photo.thumbnailURL, photo.originalURL] {
            let width = Int(min(2048, ceil(size.width * scale)))
            let height = Int(min(2048, ceil(size.height * scale)))
            let key = "\(url.absoluteString)|\(width)x\(height)" as NSString
            if let value = decodedCache.object(forKey: key)?.decoded, let expiry = value.expiresAt, expiry > now() {
                return UIImage(cgImage: value.image, scale: scale, orientation: .up)
            }
        }
        return nil
    }

    func image(for photo: PlacePhoto, size: CGSize, scale: CGFloat) async throws -> UIImage {
        do {
            return try await image(at: photo.thumbnailURL, size: size, scale: scale)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            EnrichmentDiagnostics.event("image_loader", "failure", detail: EnrichmentDiagnostics.failure(error))
            let useOriginal = switch error {
            case Failure.http(404), Failure.http(410), Failure.invalidImage: true
            default: false
            }
            guard useOriginal, photo.originalURL != photo.thumbnailURL else {
                throw error
            }
            return try await image(at: photo.originalURL, size: size, scale: scale)
        }
    }

    func image(at url: URL, size: CGSize, scale: CGFloat) async throws -> UIImage {
        try checkActive()
        guard EnrichmentValidation.imageURL(url) else {
            throw Failure.unsupportedURL
        }
        guard size.width.isFinite, size.height.isFinite, scale.isFinite,
              size.width > 0, size.height > 0, scale > 0, scale <= 4
        else {
            throw Failure.invalidSize
        }
        let width = size.width * scale
        let height = size.height * scale
        guard width.isFinite, height.isFinite else {
            throw Failure.invalidSize
        }
        let key = Key(url: url, width: Int(min(2048, ceil(width))), height: Int(min(2048, ceil(height))))
        let cacheKey = "\(url.absoluteString)|\(key.width)x\(key.height)" as NSString
        if let entry = decodedCache.object(forKey: cacheKey), let expiry = entry.decoded.expiresAt, expiry > now() {
            EnrichmentDiagnostics.event("image_loader", "memory_hit")
            return UIImage(cgImage: entry.decoded.image, scale: scale, orientation: .up)
        }
        EnrichmentDiagnostics.event("image_loader", "memory_miss")
        decodedCache.removeObject(forKey: cacheKey)
        let value = try await images.value(for: key) { [self] in
            let downloaded = try await downloads.value(for: url) { [self] in
                if let cooldown = cooldowns[url.host ?? ""], cooldown.until > now() {
                    throw Failure.rateLimited(cooldown.status, cooldown.until)
                }
                let task = Task.detached(priority: .utility) { [session, delegate, now] in
                    try await Self.download(url, session: session, delegate: delegate, now: now)
                }
                do {
                    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                } catch let Failure.rateLimited(status, until) {
                    cooldowns[url.host ?? ""] = (status, until)
                    throw Failure.rateLimited(status, until)
                }
            }
            try Task.checkCancellation()
            let task = Task.detached(priority: .utility) {
                try Self.downsample(downloaded, width: key.width, height: key.height)
            }
            let decoded = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            try checkActive()
            if let expiry = decoded.expiresAt, expiry > now() {
                let cost = decoded.image.bytesPerRow * decoded.image.height
                decodedCache.setObject(Entry(decoded), forKey: cacheKey, cost: cost)
            }
            return decoded
        }
        try checkActive()
        return UIImage(cgImage: value.image, scale: scale, orientation: .up)
    }

    func invalidate() {
        guard isActive else {
            return
        }
        isActive = false
        images.invalidate()
        downloads.invalidate()
        decodedCache.removeAllObjects()
        session.invalidateAndCancel()
    }

    private func checkActive() throws {
        guard isActive else {
            throw CancellationError()
        }
        try Task.checkCancellation()
    }

    private nonisolated static func download(
        _ url: URL,
        session: URLSession,
        delegate: ImageRequestDelegate,
        now: @Sendable () -> Date,
    ) async throws -> Downloaded {
        let maximumBytes = 12 * 1024 * 1024
        var request = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy)
        request.setValue("image/jpeg,image/png,image/webp", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request, delegate: delegate)
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse,
              let responseURL = response.url,
              EnrichmentValidation.imageURL(responseURL)
        else {
            throw Failure.invalidResponse
        }
        EnrichmentDiagnostics.event("image_loader", "http_response", detail: "status=\(response.statusCode)")
        if response.statusCode == 429 || response.statusCode == 503 {
            let header = response.value(forHTTPHeaderField: "Retry-After")
            let delay = header.flatMap(TimeInterval.init).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            let until = delay.map { now().addingTimeInterval(max(1, $0)) } ?? header.flatMap(httpDate) ?? now()
                .addingTimeInterval(5)
            throw Failure.rateLimited(response.statusCode, max(now().addingTimeInterval(1), until))
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw Failure.http(response.statusCode)
        }
        guard ["image/jpeg", "image/png", "image/webp"].contains(response.mimeType ?? "")
        else {
            throw Failure.invalidResponse
        }
        guard response.expectedContentLength <= maximumBytes else {
            throw Failure.tooLarge
        }
        var data = Data()
        var chunk: [UInt8] = []
        chunk.reserveCapacity(16384)
        for try await byte in bytes {
            guard data.count + chunk.count < maximumBytes else {
                throw Failure.tooLarge
            }
            chunk.append(byte)
            if chunk.count == 16384 {
                data.append(contentsOf: chunk)
                chunk.removeAll(keepingCapacity: true)
                try Task.checkCancellation()
            }
        }
        data.append(contentsOf: chunk)
        try Task.checkCancellation()
        return Downloaded(data: data, expiresAt: memoryExpiry(response, now: now()))
    }

    private nonisolated static func downsample(_ downloaded: Downloaded, width: Int, height: Int) throws -> Decoded {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(
                  downloaded.data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary,
              ),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let sourceWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let sourceHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              sourceWidth > 0, sourceHeight > 0
        else {
            throw Failure.invalidImage
        }
        guard sourceWidth * sourceHeight <= 100_000_000 else {
            throw Failure.tooLarge
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let rotated = (5 ... 8).contains(orientation)
        let displayedWidth = rotated ? sourceHeight : sourceWidth
        let displayedHeight = rotated ? sourceWidth : sourceHeight
        // Preserve enough pixels for aspect-fill instead of upscaling a thin thumbnail.
        let factor = min(1, max(Double(width) / displayedWidth, Double(height) / displayedHeight))
        let pixels = min(2048, ceil(max(displayedWidth, displayedHeight) * factor))
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary) else {
            throw Failure.invalidImage
        }
        try Task.checkCancellation()
        EnrichmentDiagnostics.event("image_loader", "decoded", detail: "width=\(image.width) height=\(image.height)")
        return Decoded(image: image, expiresAt: downloaded.expiresAt)
    }

    private nonisolated static func memoryExpiry(_ response: HTTPURLResponse, now: Date) -> Date? {
        let directives = (response.value(forHTTPHeaderField: "Cache-Control") ?? "").lowercased().split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !directives.contains("no-store"),
              !directives.contains(where: { $0 == "no-cache" || $0.hasPrefix("no-cache=") }),
              response.value(forHTTPHeaderField: "Vary") != "*"
        else {
            return nil
        }
        if let directive = directives.first(where: { $0.hasPrefix("max-age=") }),
           let age = TimeInterval(directive.dropFirst(8).trimmingCharacters(in: CharacterSet(charactersIn: "\""))),
           age.isFinite
        {
            let reportedAge = TimeInterval(response.value(forHTTPHeaderField: "Age") ?? "0") ?? 0
            let apparentAge = response.value(forHTTPHeaderField: "Date").flatMap(httpDate).map { max(
                0,
                now.timeIntervalSince($0),
            ) } ?? 0
            let elapsed = reportedAge.isFinite ? max(reportedAge, apparentAge) : apparentAge
            return now.addingTimeInterval(max(0, min(3600, age - elapsed)))
        }
        guard let expires = response.value(forHTTPHeaderField: "Expires"), let expiry = httpDate(expires),
              expiry > now
        else {
            return nil
        }
        return min(expiry, now.addingTimeInterval(3600))
    }

    private nonisolated static func httpDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }
}

private final class ImageRequestDelegate: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        didFinishCollecting metrics: URLSessionTaskMetrics,
    ) {
        let cached = metrics.transactionMetrics.last?.resourceFetchType == .localCache
        EnrichmentDiagnostics.event(
            "image_loader",
            "transport",
            detail: "http_cache_hit=\(cached) transactions=\(metrics.transactionMetrics.count)",
        )
    }

    nonisolated func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void,
    ) {
        guard let url = request.url, EnrichmentValidation.imageURL(url) else {
            completionHandler(nil)
            return
        }
        var sanitized = request
        sanitized.setValue(nil, forHTTPHeaderField: "Authorization")
        sanitized.setValue(nil, forHTTPHeaderField: "Proxy-Authorization")
        sanitized.setValue(nil, forHTTPHeaderField: "Cookie")
        completionHandler(sanitized)
    }

    nonisolated func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?)
            -> Void,
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
