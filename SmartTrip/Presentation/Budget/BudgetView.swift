import SwiftUI
import Charts
import Observation

private struct BudgetRepositoryKey: EnvironmentKey { static let defaultValue: (any BudgetRepository)? = nil }
private struct ExchangeServiceKey: EnvironmentKey { static let defaultValue: (any ExchangeRateService)? = nil }
extension EnvironmentValues {
    var budgetRepository: (any BudgetRepository)? { get { self[BudgetRepositoryKey.self] } set { self[BudgetRepositoryKey.self] = newValue } }
    var exchangeRateService: (any ExchangeRateService)? { get { self[ExchangeServiceKey.self] } set { self[ExchangeServiceKey.self] = newValue } }
}
extension ExpenseCategory {
    var color: Color {
        switch self { case .accommodation: .blue; case .transport: .green; case .food: .purple; case .activities: .pink; case .shopping: .orange; case .other: .gray }
    }
}
@MainActor @Observable final class BudgetViewModel {
    var state = BudgetState()
    var error: String?
    func load(_ repository: any BudgetRepository, tripID: UUID) {
        do { state = try repository.fetchBudget(tripID: tripID) } catch { self.error = error.localizedDescription }
    }
    func save(_ value: BudgetState, repository: any BudgetRepository, tripID: UUID) -> Bool {
        do { try repository.saveBudget(value, tripID: tripID); state = value; return true }
        catch { self.error = error.localizedDescription; return false }
    }
}
private enum BudgetDestinationFilter: Hashable {
    case all, general, destination(UUID)

    func includes(_ destinationID: UUID?) -> Bool {
        switch self {
        case .all: true
        case .general: destinationID == nil
        case .destination(let id): destinationID == id
        }
    }
}

private struct BudgetExpenseDraft: Identifiable {
    let id = UUID()
    let expense: BudgetExpense?
}

struct BudgetView: View {
    let trip: TripPlan
    var destinationID: UUID? = nil
    var general = false
    var expensesOnly = false
    @Environment(\.budgetRepository) private var repository
    @Environment(\.exchangeRateService) private var exchange
    @Environment(\.placesRepository) private var placesRepository
    @State private var model = BudgetViewModel()
    @State private var showSettings = false
    @State private var expenseEditor: BudgetExpenseDraft?
    @State private var category: ExpenseCategory?
    @State private var status: ExpenseStatus?
    @State private var scope: BudgetDestinationFilter = .all
    @State private var places: [SavedPlace] = []
    private var totals: BudgetTotals { model.state.summary(destinationID: destinationID, general: general) }
    private var expenses: [BudgetExpense] {
        model.state.expenses.filter { expense in
            (general ? expense.destinationID == nil : destinationID == nil || expense.destinationID == destinationID)
            && scope.includes(expense.destinationID)
            && (category == nil || expense.category == category) && (status == nil || expense.status == status)
        }.sorted { $0.date > $1.date }
    }
    private func money(_ value: Decimal?) -> String { value.map { $0.formatted(.currency(code: model.state.currency)) } ?? "Not set" }
    var body: some View {
        Group {
            if expensesOnly {
                List { expensesSection }
                    .listStyle(.plain).scrollContentBackground(.hidden)
                    .navigationTitle("All expenses")
            } else {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(destinationID.flatMap { id in trip.destinations.first { $0.id == id }?.name } ?? (expensesOnly ? "All expenses" : general ? "General" : "Budget"))
                    .font(.largeTitle.bold())
                Text(trip.name + " · " + TripDateFormatting.range(start: trip.startDate, end: trip.endDate)).foregroundStyle(TripStyle.secondary)
                if expensesOnly { expensesSection }
                else {
                    summary
                    if destinationID == nil && !general { destinations; categories }
                    NavigationLink {
                        BudgetView(trip: trip, destinationID: destinationID, general: general, expensesOnly: true)
                    } label: {
                        HStack { Label("All expenses", systemImage: "chart.bar"); Spacer(); Text("\(expenses.count)"); Image(systemName: "chevron.right") }
                            .padding(18).background(.white, in: RoundedRectangle(cornerRadius: 20))
                    }.buttonStyle(.plain)
                }
            }.padding(16).padding(.bottom, 80)
        }
            }
        }
        .background(TripStyle.background).foregroundStyle(TripStyle.ink).tint(TripStyle.blue)
        .toolbar { Button("Set budget", systemImage: "slider.horizontal.3") { showSettings = true }.disabled(general) }
        .overlay(alignment: .bottomTrailing) {
            Button { expenseEditor = BudgetExpenseDraft(expense: nil) } label: {
                Image(systemName: "plus").font(.title).foregroundStyle(.white).frame(width: 60, height: 60).background(TripStyle.blue, in: Circle()).shadow(radius: 4)
            }.padding(22).accessibilityLabel("Add expense")
        }
        .onAppear {
            if let repository { model.load(repository, tripID: trip.id) }
            if let placesRepository { do { places = try trip.destinations.flatMap { try placesRepository.fetchPlaces(tripID: trip.id, destinationID: $0.id) } } catch { model.error = error.localizedDescription } }
        }
        .sheet(isPresented: $showSettings) { settings }
        .sheet(item: $expenseEditor) { draft in
            ExpenseForm(expense: draft.expense, base: model.state.currency, destinationID: destinationID, destinations: trip.destinations, places: places, exchange: exchange) { value in
                guard let repository else { return false }
                var next = model.state
                next.expenses.removeAll { $0.id == value.id }; next.expenses.append(value)
                return model.save(next, repository: repository, tripID: trip.id)
            }
        }
        .alert("Budget", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) { Button("OK") {} } message: { Text(model.error ?? "") }
    }
    private var summary: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().stroke(TripStyle.panel, lineWidth: 16)
                if let limit = totals.limit, limit > 0 {
                    let spent = NSDecimalNumber(decimal: totals.spent / limit).doubleValue
                    let planned = NSDecimalNumber(decimal: totals.planned / limit).doubleValue
                    Circle().trim(from: 0, to: min(max(spent, 0), 1)).stroke(TripStyle.blue, lineWidth: 16).rotationEffect(.degrees(-90))
                    Circle().trim(from: min(max(spent, 0), 1), to: min(max(spent + planned, 0), 1)).stroke(TripStyle.blue.opacity(0.35), lineWidth: 16).rotationEffect(.degrees(-90))
                    Text(spent.formatted(.percent.precision(.fractionLength(0)))).font(.title.bold())
                } else { Text("Budget").font(.headline) }
            }.frame(width: 140, height: 140).padding(10)
            row("Budget", totals.limit); row("Spent", totals.spent); row("Planned", totals.planned)
            row("Remaining", totals.remaining); row("Available after planned", totals.available)
            if totals.missingRates > 0 { Text("\(totals.missingRates) expenses excluded: exchange rate unavailable. Totals are incomplete.").foregroundStyle(.orange) }
            if let available = totals.available, available < 0 { Text("Budget exceeded").foregroundStyle(.red) }
        }.padding(18).background(.white, in: RoundedRectangle(cornerRadius: 20))
    }
    private func row(_ title: String, _ value: Decimal?) -> some View {
        HStack { Text(title); Spacer(); Text(money(value)).bold() }.font(.subheadline)
    }
    private var destinations: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Budget by destination").font(.title3.bold())
            ForEach(trip.destinations) { destination in
                NavigationLink { BudgetView(trip: trip, destinationID: destination.id) } label: {
                    HStack {
                        Group { if let asset = destination.coverAssetName { Image(asset).resizable().scaledToFill() } else { Image(systemName: "mappin.circle").font(.title) } }.frame(width: 52, height: 52).commonsPhoto(.destination(destination)).clipped().background(TripStyle.panel).clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading) {
                            Text(destination.name).bold()
                            let sum = model.state.summary(destinationID: destination.id)
                            Text("\(money(sum.spent)) spent · \(money(sum.planned)) planned").font(.caption)
                            if let limit = sum.limit, limit > 0 { ProgressView(value: min(NSDecimalNumber(decimal: sum.spent / limit).doubleValue, 1)) }
                        }
                        Spacer(); Text(money(model.state.destinationLimits[destination.id])).font(.caption)
                    }
                }
            }
            NavigationLink { BudgetView(trip: trip, general: true) } label: {
                HStack {
                    Image(systemName: "airplane").frame(width: 52, height: 52).background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading) {
                        Text("General").bold()
                        let general = model.state.summary(general: true)
                        Text("\(money(general.spent)) spent · \(money(general.planned)) planned").font(.caption)
                    }
                    Spacer(); Image(systemName: "chevron.right")
                }
            }
            if let limit = model.state.limit {
                let allocated = model.state.destinationLimits.values.reduce(0,+)
                row("Unallocated before general expenses", limit - allocated)
            }
        }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 20))
    }
    private var categories: some View {
        VStack(alignment: .leading) {
            Text("Spending by category").font(.title3.bold())
            if totals.spent == 0 { Text("No actual expenses yet").foregroundStyle(TripStyle.secondary) }
            else {
                Chart(ExpenseCategory.allCases) { item in
                    let sum = model.state.expenses.filter { $0.category == item && $0.status == .actual }.compactMap { $0.converted(to: model.state.currency) }.reduce(0,+)
                    SectorMark(angle: .value("Spent", NSDecimalNumber(decimal: sum).doubleValue), innerRadius: .ratio(0.65), angularInset: 2).foregroundStyle(item.color)
                }.frame(height: 180)
                ForEach(ExpenseCategory.allCases) { item in
                    let sum = model.state.expenses.filter { $0.category == item && $0.status == .actual }.compactMap { $0.converted(to: model.state.currency) }.reduce(0,+)
                    HStack { Circle().fill(item.color).frame(width: 8, height: 8); Text(item.rawValue); Spacer(); Text(money(sum)); Text((NSDecimalNumber(decimal: sum / totals.spent).doubleValue).formatted(.percent.precision(.fractionLength(0)))) }.font(.caption)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(.white, in: RoundedRectangle(cornerRadius: 20))
    }
    private var expensesSection: some View {
        Section {
            Text("All expenses").font(.title3.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
            Picker("Destination", selection: $scope) {
                Text("All destinations").tag(BudgetDestinationFilter.all)
                Text("General").tag(BudgetDestinationFilter.general)
                ForEach(trip.destinations) { Text($0.name).tag(BudgetDestinationFilter.destination($0.id)) }
            }
            Picker("Category", selection: $category) { Text("All categories").tag(ExpenseCategory?.none); ForEach(ExpenseCategory.allCases) { Text($0.rawValue).tag(Optional($0)) } }
            Picker("Status", selection: $status) { Text("All statuses").tag(ExpenseStatus?.none); ForEach(ExpenseStatus.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) } }
                }.buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
            if expenses.isEmpty { Text("No expenses. Add your first expense.").foregroundStyle(TripStyle.secondary) }
            ForEach(expenses) { expense in
                Button { expenseEditor = BudgetExpenseDraft(expense: expense) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(expense.name).bold(); Spacer(); Text(expense.amount.formatted(.currency(code: expense.currency))) }
                        Text("\(expense.category.rawValue) · \(expense.status.rawValue.capitalized) · \(expense.date.formatted(date: .abbreviated, time: .omitted))").font(.caption)
                        if let date = expense.rateDate, let rate = expense.rate { Text("Rate \(rate.formatted()) · \(date)").font(.caption2) }
                        if expense.converted(to: model.state.currency) == nil { Text("Rate unavailable — excluded").foregroundStyle(.orange).font(.caption) }
                    }.foregroundStyle(TripStyle.ink)
                }.buttonStyle(.plain)
                .accessibilityLabel("Edit expense: \(expense.name)")
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button("Delete", role: .destructive) {
                        guard let repository else { return }; var next = model.state; next.expenses.removeAll { $0.id == expense.id }; _ = model.save(next, repository: repository, tripID: trip.id)
                    }
                }
            }
        }
    }
    private var settings: some View {
        BudgetSettings(currency: model.state.currency, amount: destinationID.flatMap { model.state.destinationLimits[$0] } ?? (destinationID == nil ? model.state.limit : nil), canChangeCurrency: destinationID == nil && model.state.expenses.isEmpty && model.state.destinationLimits.isEmpty) { currency, amount in
            guard let repository else { return false }; var next = model.state
            next.currency = currency
            if let destinationID { next.destinationLimits[destinationID] = amount } else { next.limit = amount }
            return model.save(next, repository: repository, tripID: trip.id)
        }
    }
}
struct BudgetSettings: View {
    @Environment(\.dismiss) private var dismiss
    @State var currency: String
    @State private var text = ""
    let amount: Decimal?
    let canChangeCurrency: Bool
    let save: (String, Decimal?) -> Bool
    var body: some View {
        NavigationStack { Form {
            Picker("Currency", selection: $currency) { ForEach(Locale.commonISOCurrencyCodes, id: \.self) { Text($0).tag($0) } }.disabled(!canChangeCurrency)
            TextField("Budget (optional)", text: $text).keyboardType(.decimalPad)
            Button("Save") { let value = Decimal(string: text, locale: .current); if (text.isEmpty || value != nil), save(currency, value) { dismiss() } }
        }.navigationTitle("Set budget").toolbar { Button("Cancel") { dismiss() } } }.onAppear { text = amount?.formatted(.number.grouping(.never)) ?? "" }
    }
}
struct ExpenseForm: View {
    @Environment(\.dismiss) private var dismiss
    let expense: BudgetExpense?
    let base: String
    let destinationID: UUID?
    let destinations: [DestinationPlan]
    let places: [SavedPlace]
    let exchange: (any ExchangeRateService)?
    var initialPlace: SavedPlace? = nil
    let save: (BudgetExpense) -> Bool
    @State private var name = ""
    @State private var amount = ""
    @State private var currency = "EUR"
    @State private var category = ExpenseCategory.other
    @State private var status = ExpenseStatus.planned
    @State private var date = Date()
    @State private var destination: UUID?
    @State private var place: UUID?
    @State private var saving = false
    @State private var error: String?
    var body: some View {
        NavigationStack { ScrollView { VStack(alignment: .leading, spacing: 22) {
            Text("Expense details").font(.title2.bold())
            TextField("Name", text: $name).padding(16).background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16))
            TextField("Amount", text: $amount).keyboardType(.decimalPad).padding(16).background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16))
            Picker("Currency", selection: $currency) { ForEach(Locale.commonISOCurrencyCodes, id: \.self) { Text($0).tag($0) } }
            Picker("Category", selection: $category) { ForEach(ExpenseCategory.allCases) { Text($0.rawValue).tag($0) } }
            TripSegmentedControl(options: ExpenseStatus.allCases, selection: $status) { $0.rawValue.capitalized }
            DatePicker("Date", selection: $date, displayedComponents: .date)
            HStack(alignment: .top, spacing: 12) {
            Picker("Destination", selection: $destination) { Text("General").tag(UUID?.none); ForEach(destinations) { Text($0.name).tag(Optional($0.id)) } }
            .onChange(of: destination) { if let selected = places.first(where: { $0.id == place }), selected.destinationID != destination { place = nil } }
            if destination != nil {
            Picker("Saved place", selection: $place) { Text("None").tag(UUID?.none); ForEach(places.filter { $0.destinationID == destination }) { Text($0.name).tag(Optional($0.id)) } }
            }
            }.pickerStyle(.menu).padding(12).background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16))
            if let error { Text(error).foregroundStyle(.orange) }
        }.padding(24) }.background(TripStyle.background.ignoresSafeArea())
            .foregroundStyle(TripStyle.ink).tint(TripStyle.blue)
            .navigationTitle(expense == nil ? "Add expense" : "Edit expense")
            .toolbar { Button("Cancel") { dismiss() } }
            .safeAreaInset(edge: .bottom) {
                Button { Task { await persist() } } label: {
                    Text(saving ? "Saving…" : "Save expense").font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 54)
                        .background(TripStyle.blue, in: Capsule())
                }.buttonStyle(.plain)
                    .disabled(saving || name.isEmpty || Decimal(string: amount, locale: .current) == nil)
                    .padding(.horizontal, 24).padding(.vertical, 12).background(TripStyle.background)
            }
        }
        .onAppear {
            name = expense?.name ?? initialPlace?.name ?? ""; amount = expense?.amount.formatted(.number.grouping(.never)) ?? ""; currency = expense?.currency ?? base; category = expense?.category ?? .other; status = expense?.status ?? .planned; date = expense?.date ?? Date(); destination = expense?.destinationID ?? initialPlace?.destinationID ?? destinationID; place = expense?.placeID ?? initialPlace?.id
        }
    }
    @MainActor private func persist() async {
        guard let value = Decimal(string: amount, locale: .current), value >= 0 else { error = "Enter a valid amount"; return }
        saving = true; defer { saving = false }
        var next = BudgetExpense(id: expense?.id ?? UUID(), name: name, amount: value, currency: currency, category: category, date: date, status: status, destinationID: destination, placeID: place)
        if let old = expense, old.currency == currency, old.date == date { next.rate = old.rate; next.rateDate = old.rateDate }
        else if currency != base {
            do { let quote = try await exchange?.quote(from: currency, to: base, date: date); next.rate = quote?.rate; next.rateDate = quote?.date } catch { self.error = error.localizedDescription }
        }
        guard !Task.isCancelled else { return }
        if save(next) { dismiss() } else { error = "Couldn't save. Check the details or whether this place already has an expense." }
    }
}
struct BudgetNavigationCard: View {
    let trip: TripPlan
    var destinationID: UUID? = nil
    @Environment(\.budgetRepository) private var repository
    @State private var state: BudgetState?
    var body: some View {
        NavigationLink { BudgetView(trip: trip, destinationID: destinationID) } label: {
            HStack(spacing: 14) {
                Image(systemName: "wallet.bifold").font(.title2).foregroundStyle(TripStyle.blue)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Budget").font(.system(size: 15, weight: .semibold))
                    if let state { let sum = state.summary(destinationID: destinationID); Text("\(sum.spent.formatted(.currency(code: state.currency))) spent · \(sum.limit.map { $0.formatted(.currency(code: state.currency)) } ?? "Not set")").font(.caption).foregroundStyle(TripStyle.secondary) }
                    else { Text("Not set").font(.caption) }
                }; Spacer(); Image(systemName: "chevron.right")
            }.padding(.vertical, 16)
        }.buttonStyle(.plain).onAppear { if let repository { state = try? repository.fetchBudget(tripID: trip.id) } }
    }
}
