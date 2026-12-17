import Foundation
import Observation

@MainActor @Observable
final class GeographicNamesModel {
    private var repository: any PlaceEnrichmentRepository?
    private var values: [String: String] = [:]
    private var language: String?
    private func key(_ query: PlaceEnrichmentQuery)
        -> String { "\(query.kind):\(query.name):\(String(describing: query.coordinate))" }
    func name(_ query: PlaceEnrichmentQuery, language requestedLanguage: String? = nil) -> String {
        let selectedLanguage = requestedLanguage ?? language ?? "en"
        return repository?.cachedName(for: query, language: selectedLanguage)
            ?? (selectedLanguage == language ? values[key(query)] : nil) ?? query.name
    }

    func load(
        _ queries: [PlaceEnrichmentQuery],
        language: String,
        repository: any PlaceEnrichmentRepository?,
        fetchMissing: Bool = true,
    ) async {
        guard let repository else {
            return
        }
        self.repository = repository
        if self.language != language {
            values.removeAll(); self.language = language
        }
        let valid = queries.filter { $0.coordinate?.isValid == true }
        if fetchMissing {
            for var query in valid {
                guard !Task.isCancelled, self.language == language else {
                    return
                }
                guard repository.cachedName(for: query, language: language) == nil else {
                    continue
                }
                query.language = language
                _ = try? await repository.details(for: query)
            }
        }
        for start in stride(from: 0, to: valid.count, by: 20) {
            let chunk = Array(valid[start ..< min(valid.count, start + 20)])
            guard let names = try? await repository.localizedNames(chunk, language: language), !Task.isCancelled,
                  self.language == language
            else {
                return
            }
            for (index, name) in names where chunk.indices.contains(index) {
                values[key(chunk[index])] = name
            }
        }
    }
}

extension PlaceEnrichmentQuery {
    static func destinationName(_ destination: DestinationPlan) -> Self {
        Self(
            name: destination.name,
            kind: .city,
            coordinate: destination.coordinate,
            reference: .destination(destination.id),
        )
    }
}
