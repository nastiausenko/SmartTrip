import Foundation

struct PlaceSearchDiagnostics {
    let requestedRadiusMeters: Double
    let poiRadiusMeters: Double?
    let rankingRadiusMeters: Double
    let mapKitCount: Int
    let mappedCount: Int
    let geographicCount: Int
    let categoryCount: Int
    let deduplicatedCount: Int
    let rankedCount: Int
    let categories: [String: Int]
    var sources: [String: Int] = [:]
    var networkRequests = 0
    var cacheHit = false
}
