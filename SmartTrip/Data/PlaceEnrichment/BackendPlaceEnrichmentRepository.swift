import Foundation

@MainActor
final class BackendPlaceEnrichmentRepository: PlaceEnrichmentRepository {
    private enum Key: Hashable {
        case resolve(PlaceResolveRequestDTO)
        case photos(UUID)
    }
    private enum Payload {
        case resolution(PlaceResolution)
        case photos(PlacePhotoEnrichment)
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
    private var photoCache: [UUID: Cached<PlacePhotoEnrichment>] = [:]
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
        guard isActive, let body = try? PlaceResolveRequestDTO(query) else { return nil }
        var identity = query.knownIdentity
        if let reference = query.reference, let binding = bindings[reference],
           binding.signature == body.associationKey, binding.expiresAt > now(),
           identity == nil || identity == binding.identity {
            identity = binding.identity
        }
        if identity == nil, let entry = resolutions[body], entry.expiresAt > now(),
           case let .resolved(resolved) = entry.value {
            identity = resolved
        }
        guard let identity, let entry = photoCache[identity.entityID], entry.expiresAt > now() else { return nil }
        return entry.value
    }

    func resolve(_ query: PlaceEnrichmentQuery) async throws -> PlaceResolution {
        try checkActive()
        let body = try PlaceResolveRequestDTO(query)
        EnrichmentDiagnostics.event("repository", "resolve", detail: "kind=\(body.kind) language=\(body.language) coordinate_present=\(body.coordinate != nil) country_present=\(body.countryCode != nil) admin_present=\(body.adminQid != nil || body.adminName != nil) known_id_present=\(body.entityId != nil)")
        if let reference = query.reference, let binding = bindings[reference] {
            if binding.signature == body.associationKey, binding.expiresAt > now(),
               query.knownIdentity == nil || query.knownIdentity == binding.identity {
                EnrichmentDiagnostics.event("repository", "binding_hit", detail: "entity_id=\(binding.identity.entityID)")
                return .resolved(binding.identity)
            }
            bindings[reference] = nil
        }
        if let entry = resolutions[body], entry.expiresAt > now() {
            EnrichmentDiagnostics.event("repository", "resolve_cache_hit")
            associate(query, body: body, resolution: entry.value)
            return entry.value
        }
        EnrichmentDiagnostics.event("repository", "resolve_cache_miss")
        let key = Key.resolve(body)
        try checkCooldown(key)
        let payload = try await requests.value(for: key) { [self] in
            try checkActive()
            try checkCooldown(key)
            do {
                let dto = try await client.json(PlaceResolveResponseDTO.self, path: "/api/v1/place-enrichment/resolve", method: .post, body: body)
                try checkActive()
                let resolution = try dto.domain()
                EnrichmentDiagnostics.event("repository", "resolved_response", detail: "status=\(dto.resolution.status) entity_id=\(dto.resolution.entityId?.uuidString ?? "none") candidates=\(dto.resolution.candidates.count)")
                let ttl: TimeInterval
                if case .resolved = resolution { ttl = 900 } else { ttl = 60 }
                trim(&resolutions)
                resolutions[body] = Cached(value: resolution, expiresAt: now().addingTimeInterval(ttl))
                return .resolution(resolution)
            } catch {
                EnrichmentDiagnostics.event("repository", "failure", detail: EnrichmentDiagnostics.failure(error))
                rememberCooldown(error, key: key)
                throw error
            }
        }
        try checkActive()
        guard case let .resolution(result) = payload else { throw PlaceEnrichmentError.invalidResponse }
        associate(query, body: body, resolution: result)
        return result
    }

    func photos(for identity: PlaceEntityIdentity, language: String = "uk") async throws -> PlacePhotoEnrichment {
        try checkActive()
        guard EnrichmentValidation.identity(identity) else { throw PlaceEnrichmentError.invalidQuery }
        let language = try EnrichmentValidation.language(language)
        if let entry = photoCache[identity.entityID], entry.expiresAt > now() {
            EnrichmentDiagnostics.event("repository", "photos_cache_hit", detail: "entity_id=\(identity.entityID)")
            return entry.value
        }
        EnrichmentDiagnostics.event("repository", "photos_cache_miss", detail: "entity_id=\(identity.entityID)")
        let key = Key.photos(identity.entityID)
        try checkCooldown(key)
        let payload = try await requests.value(for: key) { [self] in
            try checkActive()
            try checkCooldown(key)
            do {
                var components = URLComponents()
                components.path = "/api/v1/geo-entities/\(identity.entityID.uuidString)/enrichment"
                components.queryItems = [URLQueryItem(name: "language", value: language), URLQueryItem(name: "include", value: "photos")]
                guard let path = components.string else { throw PlaceEnrichmentError.invalidQuery }
                let dto = try await client.json(PlacePhotosResponseDTO.self, path: path)
                try checkActive()
                let value = try dto.domain(expectedID: identity.entityID)
                EnrichmentDiagnostics.event("repository", "photos_response", detail: "entity_id=\(identity.entityID) status=\(dto.photos.status) complete=\(value.isComplete) count=\(value.additional.count + (value.primary == nil ? 0 : 1))")
                let expiry: Date
                if value.isComplete && (value.status == .available || value.status == .missing) {
                    expiry = value.expiresAt ?? now().addingTimeInterval(60)
                } else {
                    let delay = max(5, value.retryAfterSeconds ?? 5)
                    expiry = now().addingTimeInterval(TimeInterval(delay))
                }
                trim(&photoCache)
                photoCache[identity.entityID] = Cached(value: value, expiresAt: expiry)
                return .photos(value)
            } catch {
                EnrichmentDiagnostics.event("repository", "failure", detail: EnrichmentDiagnostics.failure(error))
                if case BackendHTTPError.http(status: 404, problem: _, retryAfter: _) = error {
                    forget(identity.entityID)
                }
                rememberCooldown(error, key: key)
                throw error
            }
        }
        try checkActive()
        guard case let .photos(value) = payload else { throw PlaceEnrichmentError.invalidResponse }
        return value
    }

    func invalidate() {
        isActive = false
        requests.invalidate()
        resolutions.removeAll()
        photoCache.removeAll()
        bindings.removeAll()
        cooldowns.removeAll()
        globalCooldown = nil
    }

    private func associate(_ query: PlaceEnrichmentQuery, body: PlaceResolveRequestDTO, resolution: PlaceResolution) {
        guard let reference = query.reference, case let .resolved(identity) = resolution else { return }
        if bindings.count >= capacity { bindings.removeValue(forKey: bindings.keys.first ?? reference) }
        bindings[reference] = Binding(signature: body.associationKey, identity: identity, expiresAt: now().addingTimeInterval(86_400))
    }

    private func forget(_ id: UUID) {
        photoCache[id] = nil
        bindings = bindings.filter { $0.value.identity.entityID != id }
        resolutions = resolutions.filter {
            if case let .resolved(identity) = $0.value.value { return identity.entityID != id }
            return true
        }
    }

    private func trim<T>(_ cache: inout [PlaceResolveRequestDTO: Cached<T>]) {
        cache = cache.filter { $0.value.expiresAt > now() }
        if cache.count >= capacity, let key = cache.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
            cache[key] = nil
        }
    }

    private func trim<T>(_ cache: inout [UUID: Cached<T>]) {
        cache = cache.filter { $0.value.expiresAt > now() }
        if cache.count >= capacity, let key = cache.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
            cache[key] = nil
        }
    }

    private func checkActive() throws {
        guard isActive else { throw CancellationError() }
        try Task.checkCancellation()
    }

    private func checkCooldown(_ key: Key) throws {
        if let cooldown = globalCooldown, cooldown.until > now() { throw cooldown.error }
        globalCooldown = nil
        if let cooldown = cooldowns[key], cooldown.until > now() { throw cooldown.error }
        cooldowns[key] = nil
    }

    private func rememberCooldown(_ error: Error, key: Key) {
        guard isActive, let failure = error as? BackendHTTPError,
              case let .http(status, _, retryAfter) = failure, [429, 503].contains(status) else { return }
        let delay: TimeInterval
        if let retryAfter, let seconds = TimeInterval(retryAfter), seconds.isFinite {
            delay = max(1, seconds)
        } else if let retryAfter, let date = Self.httpDate(retryAfter) {
            delay = max(1, date.timeIntervalSince(now()))
        } else {
            delay = 5
        }
        if cooldowns.count >= capacity { cooldowns.removeAll() }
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
