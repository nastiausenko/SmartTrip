import Foundation

enum ExpenseCategory: String, Codable, CaseIterable, Identifiable {
    case accommodation = "Accommodation", transport = "Transport", food = "Food & Drinks", activities = "Activities",
         shopping = "Shopping", other = "Other"
    var id: String { rawValue }
}

enum ExpenseStatus: String, Codable, CaseIterable { case planned, actual }
struct BudgetExpense: Identifiable, Codable {
    var id = UUID()
    var name: String
    var amount: Decimal
    var currency: String
    var category: ExpenseCategory
    var date: Date
    var status: ExpenseStatus
    var destinationID: UUID?
    var placeID: UUID?
    var rate: Decimal?
    var rateDate: String?
    func converted(to base: String) -> Decimal? {
        if currency == base {
            return amount
        }
        guard let rate, rate > 0 else {
            return nil
        }
        var value = amount * rate
        var result = Decimal()
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = base
        NSDecimalRound(&result, &value, formatter.maximumFractionDigits, .plain)
        return result
    }
}

struct BudgetState: Codable {
    var currency = "EUR"
    var limit: Decimal?
    var destinationLimits: [UUID: Decimal] = [:]
    var expenses: [BudgetExpense] = []
    func summary(destinationID: UUID? = nil, general: Bool = false) -> BudgetTotals {
        let selected = expenses
            .filter { general ? $0.destinationID == nil : destinationID == nil || $0.destinationID == destinationID }
        return BudgetTotals(
            limit: general ? nil : destinationID
                .flatMap { destinationLimits[$0] } ?? (destinationID == nil ? limit : nil),
            spent: selected.filter { $0.status == .actual }.compactMap { $0.converted(to: currency) }.reduce(0,+),
            planned: selected.filter { $0.status == .planned }.compactMap { $0.converted(to: currency) }.reduce(0,+),
            missingRates: selected.filter { $0.converted(to: currency) == nil }.count,
        )
    }

    func validate() throws {
        let codes = Set(Locale.commonISOCurrencyCodes)
        guard codes.contains(currency), limit.map({ $0 >= 0 }) ?? true,
              destinationLimits.values.allSatisfy({ $0 >= 0 }),
              Set(expenses.map(\.id)).count == expenses.count
        else {
            throw BudgetError.invalid
        }
        for expense in expenses {
            guard !expense.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !expense.amount.isNaN,
                  expense.amount >= 0,
                  codes.contains(expense.currency), expense.rate.map({ $0 > 0 }) ?? true,
                  expense.rate == nil || expense.rateDate != nil
            else {
                throw BudgetError.invalid
            }
        }
        let places = expenses.compactMap(\.placeID)
        guard Set(places).count == places.count else {
            throw BudgetError.duplicatePlace
        }
    }
}

struct BudgetTotals {
    let limit: Decimal?
    let spent: Decimal
    let planned: Decimal
    let missingRates: Int
    var remaining: Decimal? { limit.map { $0 - spent } }
    var available: Decimal? { limit.map { $0 - spent - planned } }
}

enum BudgetError: LocalizedError {
    case invalid, duplicatePlace, currencyLocked, unavailable
    var errorDescription: String? {
        switch self {
        case .invalid: L10n.text("Check amounts, currencies and linked destinations.")
        case .duplicatePlace: L10n.text("This place already has an expense. Edit the existing expense.")
        case .currencyLocked: L10n
            .text("The base currency cannot change after entering expenses or destination budgets.")
        case .unavailable: L10n
            .text("Exchange rate unavailable. The original amount will be saved and excluded from totals.")
        }
    }
}

@MainActor protocol BudgetRepository {
    func fetchBudget(tripID: UUID) throws -> BudgetState
    func saveBudget(_ budget: BudgetState, tripID: UUID) throws
}

struct ExchangeQuote: Codable {
    let rate: Decimal
    let date: String
}

@MainActor protocol ExchangeRateService {
    func quote(from: String, to: String, date: Date) async throws -> ExchangeQuote
}
