import Charts
import Observation
import SwiftUI

extension EnvironmentValues {
    @Entry var budgetRepository: any BudgetRepository?
    @Entry var exchangeRateService: any ExchangeRateService? = nil
}

extension ExpenseCategory {
    var icon: String {
        switch self {
        case .accommodation: "bed.double"
        case .transport: "tram"
        case .food: "fork.knife"
        case .activities: "ticket"
        case .shopping: "bag"
        case .other: "ellipsis.circle"
        }
    }

    var color: Color {
        switch self {
        case .accommodation: TripStyle.ExpenseCategoryPalette.accommodation
        case .transport: TripStyle.ExpenseCategoryPalette.transport
        case .food: TripStyle.ExpenseCategoryPalette.food
        case .activities: TripStyle.ExpenseCategoryPalette.activities
        case .shopping: TripStyle.ExpenseCategoryPalette.shopping
        case .other: TripStyle.ExpenseCategoryPalette.other
        }
    }

    var iconBackground: Color {
        switch self {
        case .accommodation: TripStyle.ExpenseCategoryPalette.accommodationBackground
        case .transport: TripStyle.ExpenseCategoryPalette.transportBackground
        case .food: TripStyle.ExpenseCategoryPalette.foodBackground
        case .activities: TripStyle.ExpenseCategoryPalette.activitiesBackground
        case .shopping: TripStyle.ExpenseCategoryPalette.shoppingBackground
        case .other: TripStyle.ExpenseCategoryPalette.otherBackground
        }
    }
}

@MainActor @Observable final class BudgetViewModel {
    var state = BudgetState()
    var error: String?
    func load(_ repository: any BudgetRepository, tripID: UUID) {
        do { state = try repository.fetchBudget(tripID: tripID) } catch { self.error = L10n.error(error) }
    }

    func save(_ value: BudgetState, repository: any BudgetRepository, tripID: UUID) -> Bool {
        do { try repository.saveBudget(value, tripID: tripID); state = value; return true }
        catch { self.error = L10n.error(error); return false }
    }
}

private enum BudgetDestinationFilter: Hashable {
    case all, general, destination(UUID)

    func includes(_ destinationID: UUID?) -> Bool {
        switch self {
        case .all: true
        case .general: destinationID == nil
        case let .destination(id): destinationID == id
        }
    }
}

private struct BudgetExpenseDraft: Identifiable {
    let id = UUID()
    let expense: BudgetExpense?
}

struct BudgetView: View {
    let trip: TripPlan
    var destinationID: UUID?
    var general = false
    var expensesOnly = false
    @Environment(\.calendar) private var calendar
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

    private func money(_ value: Decimal?) -> String { value
        .map { $0.formatted(.currency(code: model.state.currency).locale(L10n.locale)) } ?? L10n.text("Not set")
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if expensesOnly {
                    Text(L10n.text("All expenses"))
                } else if let destination = trip.destinations.first(where: { $0.id == destinationID }) {
                    GeographicName(query: .destinationName(destination))
                } else {
                    Text(L10n.text(general ? "General" : "Budget"))
                }
            }
            .font(.largeTitle.bold())
            Text(trip.name + " · " + TripDateFormatting.range(start: trip.startDate, end: trip.endDate))
                .foregroundStyle(TripStyle.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        Group {
            if expensesOnly {
                List {
                    pageHeader
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    expensesSection
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(16)
                .scrollContentBackground(.hidden)
                .safeAreaPadding(.bottom, 80)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        pageHeader
                        summary
                        if destinationID == nil, !general {
                            destinations; categories
                        }
                        NavigationLink {
                            BudgetView(
                                trip: trip,
                                destinationID: destinationID,
                                general: general,
                                expensesOnly: true,
                            )
                        } label: {
                            HStack {
                                Label(L10n.text("All expenses"), systemImage: "chart.bar")
                                Spacer()
                                Text("\(expenses.count)")
                                Image(systemName: "chevron.right")
                            }
                            .padding(18).background(.white, in: RoundedRectangle(cornerRadius: 20)).tripShadow()
                        }.buttonStyle(.plain)
                    }.padding(16).padding(.bottom, 80)
                }
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .background(TripStyle.background).foregroundStyle(TripStyle.ink).tint(TripStyle.blue)
        .toolbar {
            Button(L10n.text("Set budget"), systemImage: "slider.horizontal.3") { showSettings = true }
                .disabled(general)
        }
        .overlay(alignment: .bottomTrailing) {
            Button { expenseEditor = BudgetExpenseDraft(expense: nil) } label: {
                Image(systemName: "plus").font(.title).foregroundStyle(.white).frame(width: 60, height: 60).background(
                    TripStyle.blue,
                    in: Circle(),
                ).tripShadow()
            }.padding(22).accessibilityLabel(L10n.text("Add expense"))
        }
        .onAppear {
            if let repository {
                model.load(repository, tripID: trip.id)
            }
            if let placesRepository {
                do
                { places = try trip.destinations.flatMap { try placesRepository.fetchPlaces(
                    tripID: trip.id,
                    destinationID: $0.id,
                ) } } catch { model.error = L10n.error(error) }
            }
        }
        .sheet(isPresented: $showSettings) { settings }
        .sheet(item: $expenseEditor) { draft in
            ExpenseForm(
                expense: draft.expense,
                base: model.state.currency,
                destinationID: destinationID,
                destinations: trip.destinations,
                places: places,
                exchange: exchange,
            ) { value in
                guard let repository else {
                    return false
                }
                var next = model.state
                next.expenses.removeAll { $0.id == value.id }; next.expenses.append(value)
                return model.save(next, repository: repository, tripID: trip.id)
            }
        }
        .alert(
            L10n.text("Budget"),
            isPresented: Binding(get: { model.error != nil }, set: {
                if !$0 {
                    model.error = nil
                }
            }),
        ) { Button("OK") {} } message: { Text(model.error ?? "") }
    }

    private var summary: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().stroke(TripStyle.panel, lineWidth: 16)
                if let limit = totals.limit, limit > 0 {
                    let spent = NSDecimalNumber(decimal: totals.spent / limit).doubleValue
                    let planned = NSDecimalNumber(decimal: totals.planned / limit).doubleValue
                    Circle().trim(from: 0, to: min(max(spent, 0), 1)).stroke(TripStyle.blue, lineWidth: 16)
                        .rotationEffect(.degrees(-90))
                    Circle().trim(from: min(max(spent, 0), 1), to: min(max(spent + planned, 0), 1)).stroke(
                        TripStyle.blue.opacity(0.35),
                        lineWidth: 16,
                    ).rotationEffect(.degrees(-90))
                    Text(spent.formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale)))
                        .font(.title.bold())
                } else {
                    Text(L10n.text("Budget")).font(.headline)
                }
            }.frame(width: 140, height: 140).padding(10)
            row(L10n.text("Budget"), totals.limit); row(L10n.text("Spent"), totals.spent); row(
                L10n.text("Planned"),
                totals.planned,
            )
            row(L10n.text("Remaining"), totals.remaining); row(L10n.text("Available after planned"), totals.available)
            if totals.missingRates > 0 {
                Text(L10n.format(
                    "%@ expenses excluded: exchange rate unavailable. Totals are incomplete.",
                    String(describing: totals.missingRates),
                )).foregroundStyle(.orange)
            }
            if let available = totals.available,
               available < 0
            {
                Text(L10n.text("Budget exceeded")).foregroundStyle(.red)
            }
        }.padding(18).background(.white, in: RoundedRectangle(cornerRadius: 20)).tripShadow()
    }

    private func row(_ title: String, _ value: Decimal?) -> some View {
        HStack { Text(title); Spacer(); Text(money(value)).bold() }.font(.subheadline)
    }

    private var destinations: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.text("Budget by destination")).font(.title3.bold())
            ForEach(trip.destinations) { destination in
                NavigationLink { BudgetView(trip: trip, destinationID: destination.id) } label: {
                    destinationBudgetRow(icon: "mappin.and.ellipse",
                                         summary: model.state.summary(destinationID: destination.id),
                                         limit: model.state.destinationLimits[destination.id]) {
                        GeographicName(query: .destinationName(destination))
                    }
                }
                .buttonStyle(.plain)
                Divider().overlay(TripStyle.panel)
            }
            NavigationLink { BudgetView(trip: trip, general: true) } label: {
                destinationBudgetRow(icon: "airplane", summary: model.state.summary(general: true),
                                     limit: nil, showsLimit: false) {
                    Text(L10n.text("General"))
                }
            }
            .buttonStyle(.plain)
            if let limit = model.state.limit {
                let allocated = model.state.destinationLimits.values.reduce(0,+)
                row(L10n.text("Unallocated before general expenses"), limit - allocated)
            }
        }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 20)).tripShadow()
    }

    private func destinationBudgetRow<Title: View>(
        icon: String, summary: BudgetTotals, limit: Decimal?, showsLimit: Bool = true,
        @ViewBuilder title: () -> Title
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(TripStyle.blue)
                    .frame(width: 26, height: 30)
                VStack(alignment: .leading, spacing: 6) {
                    title().font(.system(size: 15, weight: .semibold)).foregroundStyle(TripStyle.ink)
                    Text(L10n.format("%@ spent · %@ planned", money(summary.spent), money(summary.planned)))
                        .font(.caption).foregroundStyle(TripStyle.secondary)
                }
                Spacer(minLength: 8)
                if showsLimit {
                    if let limit {
                        Text(money(limit)).font(.caption).foregroundStyle(TripStyle.ink)
                    } else {
                        Text(L10n.text("Not set"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(TripStyle.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(TripStyle.background, in: Capsule())
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(TripStyle.secondary)
            }
            if let limit, limit > 0 {
                ProgressView(value: min(max(NSDecimalNumber(decimal: summary.spent / limit).doubleValue, 0), 1))
                    .tint(summary.spent > limit ? .orange : TripStyle.blue)
                    .controlSize(.small)
                    .padding(.leading, 38)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var categories: some View {
        VStack(alignment: .leading) {
            Text(L10n.text("Spending by category")).font(.title3.bold())
            if totals.spent == 0 {
                Text(L10n.text("No actual expenses yet")).foregroundStyle(TripStyle.secondary)
            } else {
                Chart(ExpenseCategory.allCases) { item in
                    let sum = model.state.expenses.filter { $0.category == item && $0.status == .actual }
                        .compactMap { $0.converted(to: model.state.currency) }.reduce(
                            0,
                            +,
                        )
                    SectorMark(
                        angle: .value(L10n.text("Spent"), NSDecimalNumber(decimal: sum).doubleValue),
                        innerRadius: .ratio(0.65),
                        angularInset: 2,
                    ).foregroundStyle(item.color)
                }.frame(height: 180)
                ForEach(ExpenseCategory.allCases) { item in
                    let sum = model.state.expenses.filter { $0.category == item && $0.status == .actual }
                        .compactMap { $0.converted(to: model.state.currency) }.reduce(
                            0,
                            +,
                        )
                    HStack {
                        BudgetCategoryIcon(category: item, compact: true)
                        Text(L10n.text(item.rawValue))
                        Spacer()
                        Text(money(sum))
                        Text((NSDecimalNumber(decimal: sum / totals.spent).doubleValue)
                            .formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale)))
                    }
                    .font(.caption)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(
            .white,
            in: RoundedRectangle(cornerRadius: 20),
        ).tripShadow()
    }

    private var expenseGroups: [(date: Date, items: [BudgetExpense])] {
        Dictionary(grouping: expenses) { calendar.startOfDay(for: $0.date) }
            .map { (date: $0.key, items: $0.value) }
            .sorted { $0.date > $1.date }
    }

    private func filterLabel<Title: View>(active: Bool, @ViewBuilder title: () -> Title) -> some View {
        HStack(spacing: 6) {
            title().lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(active ? TripStyle.selectedDayText : TripStyle.ink)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(active ? TripStyle.selectedDayBackground : Color.white, in: Capsule())
        .overlay(Capsule().strokeBorder(active ? TripStyle.blue.opacity(0.3) : Color.white, lineWidth: 1))
        .tripShadow()
    }

    private var expenseFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker(L10n.text("Destination"), selection: $scope) {
                        Text(L10n.text("All destinations")).tag(BudgetDestinationFilter.all)
                        Text(L10n.text("General")).tag(BudgetDestinationFilter.general)
                        ForEach(trip.destinations) { destination in
                            GeographicName(query: .destinationName(destination))
                                .tag(BudgetDestinationFilter.destination(destination.id))
                        }
                    }.pickerStyle(.inline)
                } label: {
                    filterLabel(active: scope != .all) {
                        switch scope {
                        case .all: Text(L10n.text("Destination"))
                        case .general: Text(L10n.text("General"))
                        case let .destination(id):
                            if let destination = trip.destinations.first(where: { $0.id == id }) {
                                GeographicName(query: .destinationName(destination))
                            }
                        }
                    }
                }
                Menu {
                    Picker(L10n.text("Category"), selection: $category) {
                        Text(L10n.text("All categories")).tag(ExpenseCategory?.none)
                        ForEach(ExpenseCategory.allCases) {
                            Label(L10n.text($0.rawValue), systemImage: $0.icon).tag(Optional($0))
                        }
                    }.pickerStyle(.inline)
                } label: {
                    filterLabel(active: category != nil) { Text(L10n.text(category?.rawValue ?? "Category")) }
                }
                Menu {
                    Picker(L10n.text("Status"), selection: $status) {
                        Text(L10n.text("All statuses")).tag(ExpenseStatus?.none)
                        ForEach(ExpenseStatus.allCases, id: \.self) {
                            Text(L10n.text($0.rawValue.capitalized)).tag(Optional($0))
                        }
                    }.pickerStyle(.inline)
                } label: {
                    filterLabel(active: status != nil) { Text(L10n.text(status?.rawValue.capitalized ?? "Status")) }
                }
            }.buttonStyle(.plain).padding(.vertical, 4)
        }
    }

    @ViewBuilder private var expensesSection: some View {
        expenseFilters
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        if expenses.isEmpty {
            Text(L10n.text("No expenses. Add your first expense."))
                .foregroundStyle(TripStyle.secondary)
                .listRowBackground(Color.white)
        }
        ForEach(expenseGroups, id: \.date) { group in
            Section {
                ForEach(group.items) { expense in
                    expenseRow(expense)
                        .listRowBackground(Color.white)
                        .listRowSeparatorTint(TripStyle.panel)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(L10n.text("Delete"), role: .destructive) {
                                guard let repository else { return }
                                var next = model.state
                                next.expenses.removeAll { $0.id == expense.id }
                                _ = model.save(next, repository: repository, tripID: trip.id)
                            }.tint(.red)
                        }
                }
            } header: {
                Text(group.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(L10n.locale)))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TripStyle.secondary)
                    .textCase(nil)
            }
        }
    }

    private func expenseRow(_ expense: BudgetExpense) -> some View {
        Button { expenseEditor = BudgetExpenseDraft(expense: expense) } label: {
            HStack(alignment: .center, spacing: 12) {
                BudgetCategoryIcon(category: expense.category)
                VStack(alignment: .leading, spacing: 5) {
                    Text(expense.name).font(.system(size: 15, weight: .semibold))
                    Text(L10n.text(expense.category.rawValue)).font(.caption).foregroundStyle(TripStyle.secondary)
                    if let date = expense.rateDate, let rate = expense.rate {
                        Text(L10n.format("Rate %@ · %@", rate.formatted(.number.locale(L10n.locale)), date))
                            .font(.caption2).foregroundStyle(TripStyle.secondary)
                    }
                    if expense.converted(to: model.state.currency) == nil {
                        Text(L10n.text("Rate unavailable — excluded")).foregroundStyle(.orange).font(.caption)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(expense.amount.formatted(.currency(code: expense.currency).locale(L10n.locale)))
                        .font(.system(size: 15, weight: .semibold))
                    ExpenseStatusBadge(status: expense.status)
                }
            }
            .foregroundStyle(TripStyle.ink).padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.format("Edit expense: %@", expense.name))
    }

    private var settings: some View {
        BudgetSettings(
            currency: model.state.currency,
            amount: destinationID
                .flatMap { model.state.destinationLimits[$0] } ?? (destinationID == nil ? model.state.limit : nil),
            canChangeCurrency: destinationID == nil && model.state.expenses.isEmpty && model.state.destinationLimits
                .isEmpty,
        ) { currency, amount in
            guard let repository else {
                return false
            }; var next = model.state
            next.currency = currency
            if let destinationID {
                next.destinationLimits[destinationID] = amount
            } else {
                next.limit = amount
            }
            return model.save(next, repository: repository, tripID: trip.id)
        }
    }
}

private struct BudgetCategoryIcon: View {
    let category: ExpenseCategory
    var compact = false

    var body: some View {
        Image(systemName: category.icon)
            .font(.system(size: compact ? 15 : 21))
            .foregroundStyle(category.color)
            .frame(width: compact ? 30 : 44, height: compact ? 30 : 44)
            .background(category.iconBackground, in: RoundedRectangle(cornerRadius: compact ? 10 : 14))
            .accessibilityHidden(true)
    }
}

private struct ExpenseStatusBadge: View {
    let status: ExpenseStatus

    var body: some View {
        Text(L10n.text(status.rawValue.capitalized))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(status == .actual ? TripStyle.expenseActualText : TripStyle.expensePlannedText)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(status == .actual ? TripStyle.expenseActualBackground : TripStyle.expensePlannedBackground,
                        in: Capsule())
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
            Picker(L10n.text("Currency"), selection: $currency) {
                ForEach(Locale.commonISOCurrencyCodes, id: \.self) { Text($0).tag($0) }
            }.disabled(!canChangeCurrency)
            TextField(L10n.text("Budget (optional)"), text: $text).keyboardType(.decimalPad)
            Button(L10n.text("Save")) {
                let value = Decimal(string: text, locale: L10n.locale); if text.isEmpty || value != nil, save(
                    currency,
                    value,
                ) {
                    dismiss()
                }
            }
        }.navigationTitle(L10n.text("Set budget")).toolbar { Button(L10n.text("Cancel")) { dismiss() } } }
            .onAppear { text = amount?.formatted(.number.grouping(.never).locale(L10n.locale)) ?? "" }
    }
}

struct ExpenseForm: View {
    @Environment(\.dismiss) private var dismiss
    let expense: BudgetExpense?
    let base: String
    let destinationID: UUID?
    let destinations: [DestinationPlan]
    let places: [SavedPlace]
    let exchange: any ExchangeRateService?
    var initialPlace: SavedPlace?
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
            Text(L10n.text("Expense details")).font(.title2.bold())
            TextField(L10n.text("Name"), text: $name).padding(16).background(
                TripStyle.panel,
                in: RoundedRectangle(cornerRadius: 16),
            ).tripShadow()
            TextField(L10n.text("Amount"), text: $amount).keyboardType(.decimalPad).padding(16).background(
                TripStyle.panel,
                in: RoundedRectangle(cornerRadius: 16),
            ).tripShadow()
            Picker(L10n.text("Currency"), selection: $currency) {
                ForEach(Locale.commonISOCurrencyCodes, id: \.self) { Text($0).tag($0) }
            }
            Picker(L10n.text("Category"), selection: $category) {
                ForEach(ExpenseCategory.allCases) { Text(L10n.text($0.rawValue)).tag($0) }
            }
            TripSegmentedControl(options: ExpenseStatus.allCases, selection: $status) {
                L10n.text($0.rawValue.capitalized)
            }
            DatePicker(L10n.text("Date"), selection: $date, displayedComponents: .date)
            HStack(alignment: .top, spacing: 12) {
                Picker(L10n.text("Destination"), selection: $destination) {
                    Text(L10n.text("General"))
                        .tag(UUID?.none)
                    ForEach(destinations) { destination in
                        GeographicName(query: .destinationName(destination)).tag(Optional(destination.id))
                    }
                }
                .onChange(of: destination) {
                    if let selected = places.first(where: { $0.id == place }),
                       selected.destinationID != destination
                    {
                        place = nil
                    }
                }
                if destination != nil {
                    Picker(L10n.text("Saved place"), selection: $place) {
                        Text(L10n.text("None"))
                            .tag(UUID?.none); ForEach(places.filter { $0.destinationID == destination }) {
                                Text($0.name).tag(Optional($0.id))
                            }
                    }
                }
            }.pickerStyle(.menu).padding(12).background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16)).tripShadow()
            if let error {
                Text(error).foregroundStyle(.orange)
            }
        }.padding(24) }.background(TripStyle.background.ignoresSafeArea())
            .foregroundStyle(TripStyle.ink).tint(TripStyle.blue)
            .navigationTitle(expense == nil ? L10n.text("Add expense") : L10n.text("Edit expense"))
            .toolbar { Button(L10n.text("Cancel")) { dismiss() } }
            .safeAreaInset(edge: .bottom) {
                Button { Task { await persist() } } label: {
                    Text(saving ? L10n.text("Saving…") : L10n.text("Save expense")).font(.system(
                        size: 17,
                        weight: .semibold,
                    ))
                    .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 54)
                    .background(TripStyle.blue, in: Capsule()).tripShadow()
                }.buttonStyle(.plain)
                    .disabled(saving || name.isEmpty || Decimal(string: amount, locale: L10n.locale) == nil)
                    .padding(.horizontal, 24).padding(.vertical, 12).background(TripStyle.background)
            }
        }
        .onAppear {
            name = expense?.name ?? initialPlace?.name ?? ""; amount = expense?.amount
                .formatted(.number.grouping(.never).locale(L10n.locale)) ?? ""; currency = expense?
                .currency ?? base; category = expense?.category ?? .other; status = expense?
                .status ?? .planned; date = expense?.date ?? Date(); destination = expense?
                .destinationID ?? initialPlace?.destinationID ?? destinationID; place = expense?
                .placeID ?? initialPlace?.id
        }
    }

    @MainActor private func persist() async {
        guard let value = Decimal(string: amount, locale: L10n.locale),
              value >= 0
        else {
            error = L10n.text("Enter a valid amount"); return
        }
        saving = true; defer { saving = false }
        var next = BudgetExpense(
            id: expense?.id ?? UUID(),
            name: name,
            amount: value,
            currency: currency,
            category: category,
            date: date,
            status: status,
            destinationID: destination,
            placeID: place,
        )
        if let old = expense, old.currency == currency,
           old.date == date
        {
            next.rate = old.rate; next.rateDate = old.rateDate
        } else if currency != base {
            do {
                let quote = try await exchange?.quote(from: currency, to: base, date: date); next.rate = quote?
                    .rate; next.rateDate = quote?.date
            } catch { self.error = L10n.error(error) }
        }
        guard !Task.isCancelled else {
            return
        }
        if save(next) {
            dismiss()
        } else {
            error = L10n.text("Couldn't save. Check the details or whether this place already has an expense.")
        }
    }
}

struct BudgetNavigationCard: View {
    let trip: TripPlan
    var destinationID: UUID?
    var isEmbedded = false

    @Environment(\.budgetRepository) private var repository
    @State private var state: BudgetState?

    private var totals: BudgetTotals? {
        state?.summary(destinationID: destinationID)
    }

    private var subtitle: String {
        guard let state, let totals else {
            return L10n.text("Not set")
        }

        let spent = totals.spent.formatted(
            .currency(code: state.currency)
                .locale(L10n.locale),
        )

        let limit = totals.limit.map {
            $0.formatted(
                .currency(code: state.currency)
                    .locale(L10n.locale),
            )
        } ?? L10n.text("Not set")

        return L10n.format("%@ spent · %@", spent, limit)
    }

    private var progress: Double? {
        guard let totals,
              let limit = totals.limit,
              limit > 0
        else {
            return nil
        }

        return NSDecimalNumber(
            decimal: totals.spent / limit,
        ).doubleValue
    }

    private var progressColor: Color {
        guard let progress else {
            return TripStyle.blue
        }

        if progress >= 1 {
            return .red
        } else if progress >= 0.8 {
            return .orange
        } else {
            return TripStyle.blue
        }
    }

    var body: some View {
        NavigationLink {
            BudgetView(
                trip: trip,
                destinationID: destinationID,
            )
        } label: {
            VStack(spacing: 0) {
                TripDetailRow(
                    title: L10n.text("Budget"),
                    subtitle: subtitle,
                    icon: "wallet.bifold",
                    contentPadding: isEmbedded ? 0 : 16,
                )

                if let progress {
                    progressSection(progress)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear {
            loadBudget()
        }
    }

    private func progressSection(_ progress: Double) -> some View {
        HStack(spacing: 12) {
            ProgressView(value: min(max(progress, 0), 1))
                .tint(progressColor)

            Text(
                progress.formatted(
                    .percent
                        .precision(.fractionLength(0))
                        .locale(L10n.locale),
                ),
            )
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(
                progress >= 0.8
                    ? progressColor
                    : TripStyle.secondary,
            )
        }
        .padding(.leading, isEmbedded ? 40 : 56)
        .padding(.trailing, isEmbedded ? 0 : 16)
        .padding(.top, isEmbedded ? 12 : 0)
        .padding(.bottom, isEmbedded ? 0 : 16)
    }

    private func loadBudget() {
        guard let repository else {
            return
        }
        state = try? repository.fetchBudget(tripID: trip.id)
    }
}
