import Foundation
import Observation

@MainActor
@Observable
final class BackendPlaceEnrichmentRepository: PlaceEnrichmentRepository {
    private enum Key: Hashable {
        case details(PlaceResolveRequestDTO)
    }

    private struct PhotoKey: Hashable {
        let entityID: UUID
        let primaryOnly: Bool
    }

    private enum Payload {
        case details(PlaceDetailsEnrichment?)
    }

    private struct Cached<Value> {
        let value: Value
        let expiresAt: Date
    }

    private struct Binding {
        let signature: PlaceResolveRequestDTO
        let identity: PlaceEntityIdentity
        let expiresAt: Date
    }

    private let client: BackendHTTPClient
    private let now: () -> Date
    private let requests: SharedAsyncRequestPool<Key, Payload>
    private var resolutions: [PlaceResolveRequestDTO: Cached<PlaceResolution>] = [:]
    private var photoCache: [PhotoKey: Cached<PlacePhotoEnrichment>] = [:]
    private var associationVersions: [PlaceEnrichmentReference: Int] = [:]
    private var bindings: [PlaceEnrichmentReference: Binding] = [:]
    private var cooldowns: [Key: (until: Date, error: BackendHTTPError)] = [:]
    private var globalCooldown: (until: Date, error: BackendHTTPError)?
    private var isActive = true
    private let capacity = 128

    init(client: BackendHTTPClient, concurrency: Int = 2, now: @escaping () -> Date = Date.init) {
        self.client = client
        self.now = now
        requests = SharedAsyncRequestPool(concurrency: concurrency)
    }

    func cachedPhotos(for query: PlaceEnrichmentQuery) -> PlacePhotoEnrichment? {
        guard isActive, let body = try? PlaceResolveRequestDTO(query),
              canReadAssociation(query, body: body)
        else {
            return nil
        }
        var identity = query.knownIdentity
        if let reference = query.reference, let binding = bindings[reference],
           binding.signature == body.associationKey, binding.expiresAt > now(),
           identity == nil || identity == binding.identity
        {
            identity = binding.identity
        }
        if identity == nil, let entry = resolutions[body], entry.expiresAt > now(),
           case let .resolved(resolved) = entry.value
        {
            identity = resolved
        }
        guard let identity else {
            return nil
        }
        return cachedPhoto(identity.entityID, primaryOnly: true) ?? cachedPhoto(identity.entityID, primaryOnly: false)
    }

    private func cachedPhoto(_ id: UUID, primaryOnly: Bool) -> PlacePhotoEnrichment? {
        guard let entry = photoCache[PhotoKey(entityID: id, primaryOnly: primaryOnly)],
              entry.expiresAt > now()
        else {
            return nil
        }
        return entry.value
    }

    private var namesCache: [String: String] = [:]
    private var detailsCache: [PlaceResolveRequestDTO: Cached<PlaceDetailsEnrichment?>] = [:]

    func cachedName(for query: PlaceEnrichmentQuery, language: String) -> String? {
        guard isActive, let body = try? PlaceResolveRequestDTO(query),
              canReadAssociation(query, body: body)
        else {
            return nil
        }
        return namesCache["\(language):\(body.associationKey.hashValue)"]
    }

    func localizedNames(_ queries: [PlaceEnrichmentQuery], language: String) async throws -> [Int: String] {
        try checkActive()
        var result: [Int: String] = [:]
        for (index, query) in queries.enumerated() {
            if let name = cachedName(for: query, language: language) {
                result[index] = name
            }
        }
        return result
    }

    func details(for query: PlaceEnrichmentQuery) async throws -> PlaceDetailsEnrichment? {
        try checkActive()
        let body = try PlaceResolveRequestDTO(query)
        let version = query.reference.map { associationVersions[$0, default: 0] }
        if let cached = detailsCache[body], cached.expiresAt > now() {
            EnrichmentDiagnostics.event("repository", "enrichment_cache", detail: "source=memory kind=\(body.kind)")
            if let identity = cached.value?.identity {
                associate(query, body: body, resolution: .resolved(identity))
            }
            return cached.value
        }
        EnrichmentDiagnostics.event(
            "repository",
            "enrichment_cache",
            detail: "source=backend kind=\(body.kind) language=\(body.language)",
        )
        var identifiedQuery = query
        if identifiedQuery.knownIdentity == nil,
           let reference = query.reference, let binding = bindings[reference],
           binding.signature == body.associationKey, binding.expiresAt > now()
        {
            identifiedQuery.knownIdentity = binding.identity
        }
        let requestBody = try PlaceResolveRequestDTO(identifiedQuery)
        let key = Key.details(body)
        try checkCooldown(key)
        let payload = try await requests.value(for: key) { [self] in
            struct Metadata: Decodable { let description: String?; let url: URL; let language: String }
            struct Response: Decodable {
                let resolution: PlaceResolveResponseDTO.Resolution
                let enrichment: PlacePhotosResponseDTO?
                let description: Metadata?
                let localizedName: String?
            }
            do {
                try checkActive()
                try checkCooldown(key)
                let dto = try await client.json(
                    Response.self,
                    path: "/api/v1/place-enrichment/enrich",
                    method: .post,
                    body: requestBody,
                )
                try checkActive()
                let resolution = try PlaceResolveResponseDTO(resolution: dto.resolution).domain()
                EnrichmentDiagnostics.event(
                    "repository",
                    "enrichment_response",
                    detail: "resolution=\(dto.resolution.status) entity_id=\(dto.resolution.entityId?.uuidString ?? "none") localized_name=\(dto.localizedName != nil) photos=\((dto.enrichment?.photos.additional.count ?? 0) + (dto.enrichment?.photos.primary == nil ? 0 : 1))",
                )
                let cacheResolution = if case .ambiguous = resolution {
                    false
                } else {
                    true
                }
                if cacheResolution {
                    resolutions[body] = Cached(
                        value: resolution,
                        expiresAt: now().addingTimeInterval(900),
                    )
                }
                guard case let .resolved(identity) = resolution, let enrichment = dto.enrichment else {
                    if cacheResolution {
                        detailsCache[body] = Cached(value: nil, expiresAt: now().addingTimeInterval(60))
                    }
                    return .details(nil)
                }
                let photos = try enrichment.domain(expectedID: identity.entityID)
                let expiry = photos.isComplete ? (photos.expiresAt ?? now().addingTimeInterval(60)) : now()
                    .addingTimeInterval(TimeInterval(max(
                        5,
                        photos.retryAfterSeconds ?? 5,
                    )))
                photoCache[PhotoKey(entityID: identity.entityID, primaryOnly: true)] = Cached(
                    value: photos,
                    expiresAt: expiry,
                )
                if let name = dto
                    .localizedName
                {
                    namesCache["\(body.language):\(body.associationKey.hashValue)"] = name
                }
                let value = PlaceDetailsEnrichment(
                    photos: photos,
                    description: dto.description?.description,
                    wikipediaURL: (dto.description?.url)
                        .flatMap { EnrichmentValidation.wikipediaURL($0) ? $0 : nil },
                    language: dto.description?.language,
                    identity: identity,
                    localizedName: dto.localizedName,
                )
                if detailsCache.count >= capacity {
                    detailsCache.removeAll()
                }
                detailsCache[body] = Cached(value: value, expiresAt: expiry)
                return .details(value)
            } catch {
                rememberCooldown(error, key: key)
                throw error
            }
        }
        try checkActive()
        guard case let .details(value) = payload else {
            throw PlaceEnrichmentError.invalidResponse
        }
        if let reference = query.reference, associationVersions[reference, default: 0] != version {
            throw CancellationError()
        }
        if let identity = value?.identity {
            associate(query, body: body, resolution: .resolved(identity))
        }
        return value
    }

    func resetAssociation(for reference: PlaceEnrichmentReference) {
        associationVersions[reference, default: 0] += 1
        bindings[reference] = nil
    }

    private func canReadAssociation(_ query: PlaceEnrichmentQuery, body: PlaceResolveRequestDTO) -> Bool {
        guard let reference = query.reference, associationVersions[reference] != nil else {
            return true
        }
        guard let binding = bindings[reference] else {
            return false
        }
        return binding.signature == body.associationKey
    }

    func invalidate() {
        isActive = false
        requests.invalidate()
        namesCache.removeAll()
        detailsCache.removeAll()
        resolutions.removeAll()
        photoCache.removeAll()
        bindings.removeAll()
        associationVersions.removeAll()
        cooldowns.removeAll()
        globalCooldown = nil
    }

    private func associate(_ query: PlaceEnrichmentQuery, body: PlaceResolveRequestDTO, resolution: PlaceResolution) {
        guard let reference = query.reference, case let .resolved(identity) = resolution else {
            return
        }
        if bindings.count >= capacity {
            bindings.removeValue(forKey: bindings.keys.first ?? reference)
        }
        bindings[reference] = Binding(
            signature: body.associationKey,
            identity: identity,
            expiresAt: now().addingTimeInterval(86400),
        )
    }

    private func checkActive() throws {
        guard isActive else {
            throw CancellationError()
        }
        try Task.checkCancellation()
    }

    private func checkCooldown(_ key: Key) throws {
        if let cooldown = globalCooldown, cooldown.until > now() {
            throw cooldown.error
        }
        globalCooldown = nil
        if let cooldown = cooldowns[key], cooldown.until > now() {
            throw cooldown.error
        }
        cooldowns[key] = nil
    }

    private func rememberCooldown(_ error: Error, key: Key) {
        guard isActive, let failure = error as? BackendHTTPError,
              case let .http(status, _, retryAfter) = failure, [429, 503].contains(status)
        else {
            return
        }
        let delay: TimeInterval = if let retryAfter, let seconds = TimeInterval(retryAfter), seconds.isFinite {
            max(1, seconds)
        } else if let retryAfter, let date = Self.httpDate(retryAfter) {
            max(1, date.timeIntervalSince(now()))
        } else {
            5
        }
        if cooldowns.count >= capacity {
            cooldowns.removeAll()
        }
        let until = now().addingTimeInterval(delay)
        cooldowns[key] = (until, failure)
        if status == 429, globalCooldown == nil || (globalCooldown?.until ?? until) < until {
            globalCooldown = (until, failure)
        }
    }

    private static func httpDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }
}
