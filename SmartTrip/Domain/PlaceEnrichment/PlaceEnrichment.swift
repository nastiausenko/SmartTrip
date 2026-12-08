import Foundation

struct PlaceEntityIdentity: Hashable {
    let entityID: UUID
    let wikidataID: String
}

enum PlaceEnrichmentReference: Hashable {
    case destination(UUID)
    case savedPlace(UUID)
    case mapKitPlace(String)
}

struct PlaceEnrichmentQuery: Hashable {
    enum Kind: String, Encodable, Hashable { case city, place }
    enum TypeHint: String, Encodable, Hashable { case museum, landmark, nature, food, cafe, university }

    var name: String
    var kind: Kind
    var language: String = "uk"
    var coordinate: GeographicCoordinate?
    var countryCode: String?
    var adminQID: String?
    var adminName: String?
    var typeHint: TypeHint?
    var knownIdentity: PlaceEntityIdentity?
    // Local association only. Never serialized or sent to the shared server catalog.
    var reference: PlaceEnrichmentReference?
}

struct PlaceEntityCandidate: Identifiable {
    var id: String { wikidataID }
    let identity: PlaceEntityIdentity?
    let wikidataID: String
    let name: String
    let kind: String
    let coordinate: GeographicCoordinate?
    let countryCode: String?
    let adminQIDs: [String]
    let adminNames: [String]
}

enum PlaceResolution {
    case resolved(PlaceEntityIdentity)
    case ambiguous([PlaceEntityCandidate])
    case notFound
}

struct PlacePhoto: Identifiable {
    let id: UUID
    let providerID: String
    let originalURL: URL
    let thumbnailURL: URL
    let width: Int
    let height: Int
    let author: String
    let authorURL: URL?
    let license: String
    let licenseURL: URL
    let attribution: String
    let sourceURL: URL
    let evidenceURL: URL
    let altText: String?
}

struct PlacePhotoEnrichment {
    enum Status: Equatable {
        case available
        case missing
        case temporarilyUnavailable
        case unknown(String)
    }

    let entityID: UUID
    let status: Status
    let primary: PlacePhoto?
    let additional: [PlacePhoto]
    let isComplete: Bool
    let fetchedAt: Date?
    let expiresAt: Date?
    let errorCode: String?
    let retryAfterSeconds: Int?
}

@MainActor
protocol PlaceEnrichmentRepository {
    func cachedPhotos(for query: PlaceEnrichmentQuery) -> PlacePhotoEnrichment?
    func resolve(_ query: PlaceEnrichmentQuery) async throws -> PlaceResolution
    func primaryPhoto(for identity: PlaceEntityIdentity, language: String) async throws -> PlacePhotoEnrichment
    func photos(for identity: PlaceEntityIdentity, language: String) async throws -> PlacePhotoEnrichment
    func details(for query: PlaceEnrichmentQuery) async throws -> PlaceDetailsEnrichment?
    func localizedNames(_ queries: [PlaceEnrichmentQuery], language: String) async throws -> [Int: String]
    func invalidate()
}

enum PlaceEnrichmentError: Error {
    case invalidQuery
    case invalidResponse
    case busy
}


extension PlaceEnrichmentRepository {
    func localizedNames(_ queries: [PlaceEnrichmentQuery], language: String) async throws -> [Int: String] { [:] }
    func details(for query: PlaceEnrichmentQuery) async throws -> PlaceDetailsEnrichment? {
        guard case let .resolved(identity) = try await resolve(query) else { return nil }
        return PlaceDetailsEnrichment(photos: try await primaryPhoto(for: identity, language: query.language), description: nil, wikipediaURL: nil, language: nil)
    }

    func primaryPhoto(for identity: PlaceEntityIdentity, language: String) async throws -> PlacePhotoEnrichment {
        try await photos(for: identity, language: language)
    }
    func cachedPhotos(for query: PlaceEnrichmentQuery) -> PlacePhotoEnrichment? { nil }
}

struct PlaceDetailsEnrichment {
    let photos: PlacePhotoEnrichment
    let description: String?
    let wikipediaURL: URL?
    let language: String?
    var identity: PlaceEntityIdentity? = nil
}
