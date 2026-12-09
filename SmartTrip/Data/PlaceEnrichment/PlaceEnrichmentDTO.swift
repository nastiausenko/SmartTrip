import Foundation

struct PlaceResolveRequestDTO: Encodable, Hashable {
    struct Identity: Encodable, Hashable {
        let provider = "wikidata"
        let externalId: String
    }

    let name: String
    let kind: String
    let language: String
    let coordinate: GeographicCoordinate?
    let countryCode: String?
    let adminQid: String?
    let adminName: String?
    let typeHint: String?
    let entityId: UUID?
    let identificationLanguage: String?
    let knownIdentity: Identity?

    init(_ query: PlaceEnrichmentQuery) throws {
        identificationLanguage = nil
        name = query.name.precomposedStringWithCompatibilityMapping.split(whereSeparator: \.isWhitespace)
            .joined(separator: " ").lowercased()
        kind = query.kind.rawValue
        language = try EnrichmentValidation.language(query.language)
        coordinate = query.coordinate
        countryCode = query.countryCode?.uppercased()
        adminQid = query.adminQID
        adminName = query.adminName
            .map {
                $0.precomposedStringWithCompatibilityMapping.split(whereSeparator: \.isWhitespace)
                    .joined(separator: " ")
                    .lowercased()
            }
        typeHint = query.typeHint?.rawValue
        entityId = query.knownIdentity?.entityID
        knownIdentity = query.knownIdentity.map { Identity(externalId: $0.wikidataID) }
        guard !name.isEmpty, name.count <= 200, coordinate?.isValid != false,
              query.kind != .city || query.typeHint == nil,
              countryCode.map({ $0.count == 2 && $0.utf8.allSatisfy { (65 ... 90).contains($0) } }) ?? true,
              adminQid.map(EnrichmentValidation.qid) ?? true,
              (adminName?.count ?? 0) <= 200,
              query.knownIdentity.map({ EnrichmentValidation.identity($0) }) ?? true
        else {
            throw PlaceEnrichmentError.invalidQuery
        }
    }

    var associationKey: Self {
        Self(
            name: name,
            kind: kind,
            language: "",
            coordinate: coordinate,
            countryCode: countryCode,
            adminQid: adminQid,
            adminName: adminName,
            typeHint: typeHint,
            entityId: nil,
            knownIdentity: nil,
        )
    }

    private init(
        name: String,
        kind: String,
        language: String,
        coordinate: GeographicCoordinate?,
        countryCode: String?,
        adminQid: String?,
        adminName: String?,
        typeHint: String?,
        entityId: UUID?,
        knownIdentity: Identity?,
    ) {
        identificationLanguage = nil
        self.name = name
        self.kind = kind
        self.language = language
        self.coordinate = coordinate
        self.countryCode = countryCode
        self.adminQid = adminQid
        self.adminName = adminName
        self.typeHint = typeHint
        self.entityId = entityId
        self.knownIdentity = knownIdentity
    }
}

struct PlaceResolveResponseDTO: Decodable {
    struct Resolution: Decodable {
        let status: String
        let entityId: UUID?
        let candidates: [Candidate]
    }

    struct Candidate: Decodable {
        let entityId: UUID?
        let qid: String
        let name: String
        let kind: String
        let coordinate: GeographicCoordinate?
        let countryCode: String?
        let adminQids: [String]
        let adminNames: [String]

        func domain() throws -> PlaceEntityCandidate {
            guard EnrichmentValidation.qid(qid), !name.isEmpty, name.count <= 512,
                  coordinate?.isValid != false, adminQids.allSatisfy(EnrichmentValidation.qid)
            else {
                throw PlaceEnrichmentError.invalidResponse
            }
            let identity = entityId.map { PlaceEntityIdentity(entityID: $0, wikidataID: qid) }
            guard identity.map(EnrichmentValidation.identity) ?? true
            else {
                throw PlaceEnrichmentError.invalidResponse
            }
            return PlaceEntityCandidate(
                identity: identity,
                wikidataID: qid,
                name: name,
                kind: kind,
                coordinate: coordinate,
                countryCode: countryCode,
                adminQIDs: adminQids,
                adminNames: adminNames,
            )
        }
    }

    let resolution: Resolution

    func domain() throws -> PlaceResolution {
        guard resolution.candidates.count <= 8 else {
            throw PlaceEnrichmentError.invalidResponse
        }
        let candidates = try resolution.candidates.map { try $0.domain() }
        guard Set(candidates.map(\.wikidataID)).count == candidates.count
        else {
            throw PlaceEnrichmentError.invalidResponse
        }
        switch resolution.status {
        case "resolved":
            guard let id = resolution.entityId, candidates.count == 1, let identity = candidates[0].identity,
                  identity.entityID == id
            else {
                throw PlaceEnrichmentError.invalidResponse
            }
            return .resolved(identity)
        case "ambiguous":
            guard resolution.entityId == nil else {
                throw PlaceEnrichmentError.invalidResponse
            }
            return .ambiguous(candidates)
        case "notFound":
            guard resolution.entityId == nil, candidates.isEmpty else {
                throw PlaceEnrichmentError.invalidResponse
            }
            return .notFound
        default:
            throw PlaceEnrichmentError.invalidResponse
        }
    }
}

struct PlacePhotosResponseDTO: Decodable {
    struct Photo: Decodable {
        let imageId: UUID
        let provider: String
        let providerId: String
        let originalUrl: URL
        let thumbnailUrl: URL
        let width: Int
        let height: Int
        let author: String
        let authorUrl: URL?
        let license: String
        let licenseUrl: URL
        let attribution: String
        let sourceUrl: URL
        let evidenceUrl: URL
        let altText: String?

        func domain() throws -> PlacePhoto {
            guard imageId != EnrichmentValidation.emptyID, provider == "wikimediaCommons",
                  providerId.range(of: #"^M[1-9][0-9]*\z"#, options: .regularExpression) != nil,
                  EnrichmentValidation.imageURL(originalUrl), EnrichmentValidation.imageURL(thumbnailUrl),
                  width > 0, height > 0, !author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !license.isEmpty, !attribution.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  EnrichmentValidation.https(sourceUrl), sourceUrl.host == "commons.wikimedia.org",
                  EnrichmentValidation.https(licenseUrl),
                  ["creativecommons.org", "commons.wikimedia.org"].contains(licenseUrl.host ?? ""),
                  EnrichmentValidation.https(evidenceUrl),
                  ["www.wikidata.org", "commons.wikimedia.org"].contains(evidenceUrl.host ?? "") || EnrichmentValidation
                      .wikipediaURL(evidenceUrl),
                  authorUrl.map(EnrichmentValidation.https) ?? true
            else {
                throw PlaceEnrichmentError.invalidResponse
            }
            return PlacePhoto(
                id: imageId,
                providerID: providerId,
                originalURL: originalUrl,
                thumbnailURL: thumbnailUrl,
                width: width,
                height: height,
                author: author,
                authorURL: authorUrl,
                license: license,
                licenseURL: licenseUrl,
                attribution: attribution,
                sourceURL: sourceUrl,
                evidenceURL: evidenceUrl,
                altText: altText,
            )
        }
    }

    struct Photos: Decodable {
        let status: String
        let primary: Photo?
        let additional: [Photo]
        let isComplete: Bool
        let fetchedAt: String?
        let expiresAt: String?
        let errorCode: String?
        let retryAfterSeconds: Int?
    }

    let schemaVersion: Int
    let entityId: UUID
    let photos: Photos

    func domain(expectedID: UUID) throws -> PlacePhotoEnrichment {
        guard schemaVersion == 1, entityId == expectedID, photos.additional.count <= 12,
              (photos.retryAfterSeconds ?? 0) >= 0
        else {
            throw PlaceEnrichmentError.invalidResponse
        }
        let status: PlacePhotoEnrichment.Status
        switch photos.status {
        case "available":
            guard photos.primary != nil else {
                throw PlaceEnrichmentError.invalidResponse
            }
            status = .available
        case "missing":
            guard photos.primary == nil, photos.additional.isEmpty,
                  photos.isComplete
            else {
                throw PlaceEnrichmentError.invalidResponse
            }
            status = .missing
        case "temporarilyUnavailable": status = .temporarilyUnavailable
        default: status = .unknown(photos.status)
        }
        let primary = try photos.primary?.domain()
        var seen = Set<UUID>()
        if let primary {
            seen.insert(primary.id)
        }
        let additional = try photos.additional.map { try $0.domain() }.filter { seen.insert($0.id).inserted }
        return try PlacePhotoEnrichment(
            entityID: entityId,
            status: status,
            primary: primary,
            additional: additional,
            isComplete: photos.isComplete,
            fetchedAt: EnrichmentValidation.date(photos.fetchedAt),
            expiresAt: EnrichmentValidation.date(photos.expiresAt),
            errorCode: photos.errorCode,
            retryAfterSeconds: photos.retryAfterSeconds,
        )
    }
}

enum EnrichmentValidation {
    static func wikipediaURL(_ url: URL) -> Bool {
        https(url) && url.host?.range(of: #"^[a-z]{2,3}\.wikipedia\.org$"#, options: .regularExpression) != nil && url
            .path.hasPrefix("/wiki/")
    }

    static let emptyID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    static func language(_ value: String) throws -> String {
        guard value.count <= 35,
              value.range(of: #"^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*\z"#, options: .regularExpression) != nil
        else {
            throw PlaceEnrichmentError.invalidQuery
        }
        return value.lowercased()
    }

    static func qid(_ value: String) -> Bool {
        value.range(of: #"^Q[1-9][0-9]{0,15}\z"#, options: .regularExpression) != nil
    }

    static func identity(_ value: PlaceEntityIdentity) -> Bool {
        value.entityID != emptyID && qid(value.wikidataID)
    }

    nonisolated static func https(_ url: URL) -> Bool {
        url.scheme == "https" && url.host != nil && url.user == nil && url
            .password == nil && (url.port == nil || url.port == 443)
    }

    nonisolated static func imageURL(_ url: URL) -> Bool {
        https(url) && ["upload.wikimedia.org", "thumb.wikimedia.org"].contains(url.host ?? "")
    }

    static func date(_ value: String?) throws -> Date? {
        guard let value else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: value) else {
            throw PlaceEnrichmentError.invalidResponse
        }
        return date
    }
}
