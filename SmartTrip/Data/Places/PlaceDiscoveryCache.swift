import Foundation

@MainActor final class PlaceDiscoveryCache {
    private struct Entry { let date: Date; let candidates: [PlaceCandidate] }
    private var entries: [String: Entry] = [:]
    func candidates(for key: String) -> [PlaceCandidate]? {
        guard let entry = entries[key],
              Date().timeIntervalSince(entry.date) < 900
        else {
            entries[key] = nil; return nil
        }
        return entry.candidates
    }

    func store(_ candidates: [PlaceCandidate], for key: String) {
        if entries.count >= 128 {
            entries.removeAll()
        }
        entries[key] = Entry(date: Date(), candidates: candidates)
    }
}
