import SwiftUI

struct ChecklistContentView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: ChecklistsViewModel
    let checklistID: UUID
    private let makePackingListModel: (() -> PackingListGenerationViewModel?)?
    @State private var additionNotice: PackingListAdditionResult?
    @State private var pendingAddition: PackingListAdditionResult?
    @State private var savedAddition: PackingListAdditionResult?
    @State private var presentedGeneration: PackingListGenerationViewModel?
    @State private var filter: ChecklistFilter
    @State private var collapsed: Set<String> = []
    @State private var editing: ChecklistItem?
    @State private var deleting: ChecklistItem?
    @State private var editChecklist = false
    @State private var deleteChecklist = false

    init(
        model: ChecklistsViewModel,
        checklistID: UUID,
        initialDestinationID: UUID?,
        makePackingListModel: (() -> PackingListGenerationViewModel?)? = nil,
        additionResult: PackingListAdditionResult? = nil,
    ) {
        _additionNotice = State(initialValue: additionResult)
        self.makePackingListModel = makePackingListModel
        self.model = model; self.checklistID = checklistID
        _filter = State(initialValue: initialDestinationID.map(ChecklistFilter.destination) ?? .all)
    }

    private var checklist: Checklist? { model.trip?.checklists.first { $0.id == checklistID } }
    private var destinations: [DestinationPlan] { model.trip?.destinations ?? [] }
    private var items: [ChecklistItem] { checklist?.visibleItems(filter) ?? [] }
    private var categories: [String] {
        items.reduce(into: []) {
            result, item in if !result.contains(item.category) {
                result.append(item.category)
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let result = additionNotice {
                    Label(
                        L10n
                            .format(
                                "Added: %@ · Skipped: %@",
                                String(describing: result.addedCount),
                                String(describing: result.skippedCount),
                            ),
                        systemImage: "checkmark.circle.fill",
                    )
                    .font(.subheadline).foregroundStyle(.green).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14).background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 16)).tripShadow()
                }
                if !items.isEmpty {
                    progressCard
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        filterButton(L10n.text("All"), value: .all)
                        filterButton(L10n.text("General"), value: .general)
                        ForEach(destinations) { destination in
                            filterButton(value: .destination(destination.id)) {
                                GeographicName(query: .destinationName(destination))
                            }
                        }
                    }
                }
                if items.isEmpty {
                    ContentUnavailableView(L10n.text("No items"), systemImage: "checklist")
                }
                ForEach(categories, id: \.self) { category in categoryCard(category) }
                Button { editing = newItem() } label: {
                    Label(L10n.text("Add item"), systemImage: "plus")
                        .font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity).padding(16)
                        .overlay(Capsule().stroke(TripStyle.blue, lineWidth: 1))
                }.padding(.top, 10)
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .background(TripStyle.background.ignoresSafeArea()).tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            ChecklistHeader(title: checklist.map { ChecklistPresentation.title($0) } ?? L10n.text("Checklist"), onBack: { dismiss() }) {
                if checklist?.type == .packing, let makePackingListModel {
                    AIButton(accessibilityTitle: L10n.text("Generate packing list with AI")) {
                        presentedGeneration = makePackingListModel()
                    }
                }
                Menu {
                    Button(L10n.text("Edit checklist"), systemImage: "pencil") { editChecklist = true }
                    Button(L10n.text(checklist?.type == .packing ? "Clear checklist" : "Delete checklist"), systemImage: "trash", role: .destructive) {
                        deleteChecklist = true
                    }.foregroundStyle(.red).tint(.red)
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
            }
        }
        .navigationDestination(item: $savedAddition) { result in
            ChecklistContentView(
                model: model,
                checklistID: result.checklistID,
                initialDestinationID: nil,
                makePackingListModel: makePackingListModel,
                additionResult: result,
            )
        }
        .sheet(item: $presentedGeneration, onDismiss: {
            if let result = pendingAddition {
                model.packingItemsAdded()
                if result.checklistID == checklistID {
                    additionNotice = result; filter = .all
                } else {
                    savedAddition = result
                }
                pendingAddition = nil
            }
        }) { generation in
            PackingListGenerationSheet(model: generation) { result in
                pendingAddition = result
                presentedGeneration = nil
            }
        }
        .sheet(item: $editing) { item in
            ChecklistItemForm(draft: item, destinations: destinations) { try model.updateItem(
                $0,
                checklistID: checklistID,
            ) }
        }
        .sheet(isPresented: $editChecklist) {
            if let checklist {
                ChecklistForm(draft: checklist, onSave: model.save)
            }
        }
        .confirmationDialog(
            L10n.text("Delete item?"),
            isPresented: Binding(get: { deleting != nil }, set: {
                if !$0 {
                    deleting = nil
                }
            }),
            titleVisibility: .visible,
        ) {
            if let deleting {
                Button(L10n.format("Delete %@", String(describing: deleting.name)), role: .destructive) {
                    model.removeItem(
                        id: deleting.id,
                        checklistID: checklistID,
                    ); self.deleting = nil
                }.foregroundStyle(.red).tint(.red)
            }
            Button(L10n.text("Cancel"), role: .cancel) { deleting = nil }
        }
        .confirmationDialog(
            L10n.text(checklist?.type == .packing ? "Clear packing list?" : "Delete checklist and all its items?"),
            isPresented: $deleteChecklist,
            titleVisibility: .visible,
        ) {
            Button(L10n.text(checklist?.type == .packing ? "Clear checklist" : "Delete"), role: .destructive) {
                if let checklist {
                    if model.delete(checklist), checklist.type != .packing {
                        dismiss()
                    }
                }
            }.foregroundStyle(.red).tint(.red)
            Button(L10n.text("Cancel"), role: .cancel) {}
        }
        .alert(
            L10n.text("Couldn't update checklist"),
            isPresented: Binding(get: { model.errorMessage != nil }, set: {
                if !$0 {
                    model.errorMessage = nil
                }
            }),
        ) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
        .onChange(of: destinations.map(\.id), initial: true) {
            if case let .destination(id) = filter, !destinations.contains(where: { $0.id == id }) {
                filter = .all
            }
        }
    }

    private var progressCard: some View {
        let done = items.filter(\.isCompleted).count
        let progress = items.isEmpty ? 0 : Double(done) / Double(items.count)
        return HStack(spacing: 14) {
            Image(systemName: "checkmark.circle").font(.system(size: 30)).foregroundStyle(TripStyle.blue)
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.format("%@ of %@ items completed", String(describing: done), String(describing: items.count)))
                    .font(.system(
                        size: 17,
                        weight: .bold,
                    ))
                HStack {
                    ProgressView(value: progress); Text(
                        progress
                            .formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale)),
                    ).font(.system(size: 14))
                }
            }
        }.foregroundStyle(TripStyle.ink).padding(18).background(Color.white, in: RoundedRectangle(cornerRadius: 22)).tripShadow()
    }

    private func filterButton(_ title: String, value: ChecklistFilter) -> some View {
        filterButton(value: value) { Text(title) }
    }

    private func filterButton<Title: View>(value: ChecklistFilter, @ViewBuilder title: () -> Title) -> some View {
        Button { filter = value } label: {
            title().font(.system(size: 14)).lineLimit(1).padding(.horizontal, 18).padding(.vertical, 10)
                .foregroundStyle(filter == value ? Color.white : TripStyle.secondary)
                .background(filter == value ? TripStyle.blue : Color.white, in: Capsule())
        }.buttonStyle(.plain)
    }

    private func categoryCard(_ category: String) -> some View {
        let group = items.filter { $0.category == category }
        let allCompleted = group.allSatisfy(\.isCompleted)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    model.toggleCategory(category, checklistID: checklistID, filter: filter)
                } label: {
                    Image(systemName: allCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 23)).foregroundStyle(TripStyle.blue)
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text(allCompleted ? "Uncheck category" : "Complete category"))
                Button {
                    if collapsed.contains(category) {
                        collapsed.remove(category)
                    } else {
                        collapsed.insert(category)
                    }
                } label: {
                    HStack {
                        Image(systemName: categoryIcon(category)).foregroundStyle(TripStyle.blue).frame(width: 28)
                        Text(ChecklistPresentation.categoryTitle(category)).font(.system(size: 17, weight: .bold)).multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Text("\(group.filter(\.isCompleted).count)/\(group.count)").foregroundStyle(TripStyle.secondary)
                        Image(systemName: collapsed.contains(category) ? "chevron.down" : "chevron.up")
                            .font(.system(size: 13))
                    }.foregroundStyle(TripStyle.ink).padding(.bottom, collapsed.contains(category) ? 0 : 10)
                }.buttonStyle(.plain)
            }
            if !collapsed.contains(category) {
                ForEach(group) { item in
                    itemRow(item)
                        .contextMenu {
                            Button(L10n.text("Edit"), systemImage: "pencil") { editing = item }
                            Button(L10n.text("Move up"), systemImage: "arrow.up") { model.moveItem(
                                id: item.id,
                                by: -1,
                                checklistID: checklistID,
                                filter: filter,
                            ) }.disabled(item.id == group.first?.id)
                            Button(L10n.text("Move down"), systemImage: "arrow.down") { model.moveItem(
                                id: item.id,
                                by: 1,
                                checklistID: checklistID,
                                filter: filter,
                            ) }.disabled(item.id == group.last?.id)
                            Button(L10n.text("Delete"), systemImage: "trash", role: .destructive) { deleting = item }
                                .foregroundStyle(.red).tint(.red)
                        }
                    if item.id != group.last?.id {
                        Divider().padding(.leading, 40).padding(.vertical, 8)
                    }
                }
            }
        }.padding(16).background(Color.white, in: RoundedRectangle(cornerRadius: 22)).tripShadow()
    }

    private func itemRow(_ item: ChecklistItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button { model.changeItem(item, checklistID: checklistID) { $0.isCompleted.toggle() } } label: {
                ZStack {
                    Circle().fill(item.isCompleted ? TripStyle.blue : Color.white)
                    Circle().stroke(
                        item.isCompleted ? TripStyle.blue : TripStyle.secondary.opacity(0.6),
                        lineWidth: 1.5,
                    )
                    if item
                        .isCompleted
                    {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    }
                }.frame(width: 25, height: 25)
            }.buttonStyle(.plain).accessibilityLabel(item.isCompleted ? L10n.format(
                "Mark %@ incomplete",
                String(describing: item.name),
            ) : L10n.format("Complete %@", String(describing: item.name)))
            VStack(alignment: .leading, spacing: 5) {
                Button { editing = item } label: {
                    Text(item.name).font(.system(size: 15)).foregroundStyle(TripStyle.ink)
                        .multilineTextAlignment(.leading)
                }.buttonStyle(.plain)
                if !item.note.isEmpty {
                    Text(item.note).font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        if item.isGeneral {
                            badge(L10n.text("General"), color: TripStyle.secondary, icon: "globe")
                        } else {
                            ForEach(Array(destinations.enumerated()), id: \.element.id) { index, destination in
                                if item.destinationIDs.contains(destination.id) {
                                    badge(color: index.isMultiple(of: 2) ? TripStyle.blue : .pink, icon: "mappin") {
                                        GeographicName(query: .destinationName(destination))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if let quantity = item.quantity {
                HStack(spacing: 8) {
                    Button { model.changeItem(item, checklistID: checklistID) { $0.quantity = max(
                        1,
                        ($0.quantity ?? 1) - 1,
                    ) } } label: { Image(systemName: "minus") }.disabled(quantity <= 1)
                    Text(quantity.formatted(.number.locale(L10n.locale))).foregroundStyle(TripStyle.ink)
                        .monospacedDigit()
                    Button {
                        model
                            .changeItem(item, checklistID: checklistID) {
                                if let count = $0.quantity,
                                   count < Int.max
                                {
                                    $0.quantity = count + 1
                                }
                            }
                    } label: { Image(systemName: "plus") }
                        .disabled(quantity == Int.max)
                }.font(.system(size: 13, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 5).background(
                    TripStyle.panel,
                    in: Capsule(),
                ).buttonStyle(.plain)
            }
        }
    }

    private func badge(_ title: String, color: Color, icon: String) -> some View {
        badge(color: color, icon: icon) { Text(title) }
    }

    private func badge<Title: View>(color: Color, icon: String, @ViewBuilder title: () -> Title) -> some View {
        Label { title() } icon: { Image(systemName: icon) }.font(.system(size: 11)).lineLimit(1)
            .foregroundStyle(color).padding(.horizontal, 7).padding(.vertical, 3).background(
                color.opacity(0.1),
                in: Capsule(),
            )
    }

    private func newItem() -> ChecklistItem {
        var item = ChecklistItem(name: "")
        if case let .destination(id) = filter {
            item.isGeneral = false; item.destinationIDs = [id]
        }
        return item
    }

    private func categoryIcon(_ category: String) -> String {
        switch category.lowercased() {
        case "clothing": "tshirt"
        case "toiletries": "drop"
        case "accessories": "eyeglasses"
        case "documents": "doc.text"
        default: "list.bullet"
        }
    }
}
