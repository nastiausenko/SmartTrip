import Foundation

@MainActor final class FrankfurterExchangeRateService: ExchangeRateService {
    private var cache: [String: ExchangeQuote]
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        cache = defaults.data(forKey: "budget.publicExchangeRates").flatMap { try? JSONDecoder().decode(
            [String: ExchangeQuote].self,
            from: $0,
        ) } ?? [:]
    }

    func quote(from: String, to: String, date: Date) async throws -> ExchangeQuote {
        guard Locale.commonISOCurrencyCodes.contains(from),
              Locale.commonISOCurrencyCodes.contains(to)
        else {
            throw BudgetError.invalid
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        if from == to {
            return ExchangeQuote(rate: 1, date: day)
        }
        let key = "\(from)-\(to)-\(day)"
        if let cached = cache[key] {
            return cached
        }
        guard let url = URL(string: "https://api.frankfurter.dev/v1/\(day)?base=\(from)&symbols=\(to)")
        else {
            throw BudgetError.invalid
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw BudgetError.unavailable
            }
            struct Response: Decodable { let base: String; let date: String; let rates: [String: Decimal] }
            let result = try JSONDecoder().decode(Response.self, from: data)
            guard result.base == from, let rate = result.rates[to], rate > 0,
                  formatter.date(from: result.date) != nil
            else {
                throw BudgetError.unavailable
            }
            let quote = ExchangeQuote(rate: rate, date: result.date)
            cache[key] = quote
            try defaults.set(JSONEncoder().encode(cache), forKey: "budget.publicExchangeRates")
            return quote
        } catch {
            try Task.checkCancellation()
            let cached = cache.filter { $0.key.hasPrefix("\(from)-\(to)-") && $0.value.date <= day }.values
                .max { $0.date < $1.date }
            if let cached {
                return cached
            }
            throw error
        }
    }
}
