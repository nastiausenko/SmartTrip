import SwiftUI

struct ChecklistsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.packingListGenerationService) private var packingService
    @Environment(\.itineraryRepository) private var itineraryRepository
    @State private var pendingAddition: PackingListAdditionResult?
    @State private var savedAddition: PackingListAdditionResult?
    @State private var generationModel: PackingListGenerationViewModel?
    @State private var presentedGeneration: PackingListGenerationViewModel?
    @State private var model: ChecklistsViewModel
    @State private var showingContents = false
    @State private var editing: Checklist?
    @State private var deleting: Checklist?
    let initialDestinationID: UUID?

    init(
        tripID: UUID,
        repository: any TripRepository,
        initialDestinationID: UUID? = nil,
        onChange: @escaping () -> Void,
    ) {
        self.initialDestinationID = initialDestinationID
        _model = State(initialValue: ChecklistsViewModel(tripID: tripID, repository: repository, onChange: onChange))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.text("Organize everything for your trip"))
                    .font(.system(size: 16)).foregroundStyle(TripStyle.secondary)
                if let trip = model.trip {
                    if trip.checklists.isEmpty {
                        ContentUnavailableView(L10n.text("No checklists yet"), systemImage: "checklist")
                    }
                    ForEach(trip.checklists) { checklist in
                        NavigationLink {
                            ChecklistContentView(
                                model: model,
                                checklistID: checklist.id,
                                initialDestinationID: initialDestinationID,
                                makePackingListModel: { packingListModel(checklistID: checklist.id) },
                            )
                            .onAppear { showingContents = true }
                            .onDisappear { showingContents = false }
                        } label: {
                            checklistCard(checklist)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(L10n.text("Edit"), systemImage: "pencil") { editing = checklist }
                            Button(L10n.text(checklist.type == .packing ? "Clear checklist" : "Delete"), systemImage: "trash", role: .destructive) {
                                deleting = checklist
                            }.foregroundStyle(.red).tint(.red)
                        }
                    }
                    Button { editing = Checklist(name: "") } label: {
                        Label(L10n.text("New checklist"), systemImage: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity).padding(16)
                            .overlay(Capsule().stroke(TripStyle.blue, lineWidth: 1))
                    }.padding(.top, 12)
                } else if model.failedToLoad {
                    ContentUnavailableView {
                        Label(L10n.text("Couldn't load checklists"), systemImage: "externaldrive.badge.exclamationmark")
                    } actions: {
                        Button(L10n.text("Retry")) { model.load() }
                    }
                } else {
                    ProgressView()
                }
            }.padding(24)
        }
        .background(TripStyle.background.ignoresSafeArea())
        .tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            ChecklistHeader(title: L10n.text("Checklists"), onBack: { dismiss() }) {
                AIButton(accessibilityTitle: L10n.text("Generate packing list with AI")) {
                    presentedGeneration = packingListModel()
                }
                .disabled(model.trip == nil)
                Menu {
                    Button(L10n.text("New checklist"), systemImage: "plus") { editing = Checklist(name: "") }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
            }
        }
        .preference(key: TripTabBarHiddenKey.self, value: true)
        .task { model.load() }
        .navigationDestination(item: $savedAddition) { result in
            ChecklistContentView(
                model: model,
                checklistID: result.checklistID,
                initialDestinationID: nil,
                makePackingListModel: { packingListModel(checklistID: result.checklistID) },
                additionResult: result,
            )
        }
        .sheet(item: $presentedGeneration, onDismiss: {
            if let result = pendingAddition {
                model.packingItemsAdded()
                savedAddition = result
                pendingAddition = nil
            }
        }) { generation in
            PackingListGenerationSheet(model: generation) { result in
                pendingAddition = result
                presentedGeneration = nil
            }
        }
        .sheet(item: $editing) { checklist in ChecklistForm(draft: checklist, onSave: model.save) }
        .confirmationDialog(
            L10n.text(deleting?.type == .packing ? "Clear packing list?" : "Delete checklist?"),
            isPresented: Binding(get: { deleting != nil }, set: {
                if !$0 {
                    deleting = nil
                }
            }),
            titleVisibility: .visible,
        ) {
            if let deleting {
                Button(deleting.type == .packing ? L10n.text("Clear checklist") : L10n.format("Delete %@", String(describing: deleting.name)), role: .destructive) {
                    model.delete(deleting); self.deleting = nil
                }.foregroundStyle(.red).tint(.red)
            }
            Button(L10n.text("Cancel"), role: .cancel) { deleting = nil }
        } message: { Text(L10n.text("All items in this checklist will also be deleted.")) }
        .alert(
            L10n.text("Couldn't update checklists"),
            isPresented: Binding(
                get: { !showingContents && model.errorMessage != nil },
                set: {
                    if !$0 {
                        model.errorMessage = nil
                    }
                },
            ),
        ) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
    }

    private func packingListModel(checklistID: UUID? = nil) -> PackingListGenerationViewModel? {
        if let generationModel, generationModel.saveResult == nil {
            generationModel.targetChecklistID = checklistID
            return generationModel
        }
        guard let trip = model.trip else {
            return nil
        }
        let generation = PackingListGenerationViewModel(
            trip: trip,
            service: packingService,
            repository: model.repository,
            scope: initialDestinationID.map(PackingListScope.destination) ?? .trip,
            itineraryRepository: itineraryRepository,
        )
        generation.targetChecklistID = checklistID
        generationModel = generation
        return generation
    }

    private func checklistCard(_ checklist: Checklist) -> some View {
        let destinationID = initialDestinationID
            .flatMap { id in model.trip?.destinations.contains(where: { $0.id == id }) == true ? id : nil }
        let filter = destinationID.map(ChecklistFilter.destination) ?? .all
        let items = checklist.visibleItems(filter)
        let done = items.filter(\.isCompleted).count
        return HStack(spacing: 14) {
            Image(systemName: checklist.type.icon).font(.system(size: 29)).foregroundStyle(TripStyle.blue)
                .frame(width: 56, height: 64).background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    Text(ChecklistPresentation.title(checklist)).font(.system(size: 18, weight: .bold)).foregroundStyle(TripStyle.ink)
                    Spacer(minLength: 6)
                    if !items.isEmpty {
                        Text("\(done)/\(items.count)").foregroundStyle(TripStyle.secondary)
                    }
                }
                if !checklist.description.isEmpty {
                    Text(checklist.description).font(.system(size: 14)).foregroundStyle(TripStyle.secondary)
                }
                if items.isEmpty {
                    Text(L10n.text("No items yet")).font(.system(size: 14)).foregroundStyle(TripStyle.secondary)
                } else {
                    ProgressView(value: Double(done) / Double(items.count)).tint(TripStyle.blue)
                }
            }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TripStyle.secondary)
        }.padding(16).background(Color.white, in: RoundedRectangle(cornerRadius: 22)).tripShadow()
    }
}

struct ChecklistHeader<Actions: View>: View {
    let title: String
    let onBack: () -> Void
    @ViewBuilder let actions: () -> Actions
    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) { Image(systemName: "arrow.left").frame(width: 44, height: 44) }
                .accessibilityLabel(L10n.text("Back"))
            Text(title).font(.system(size: 21, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading)
            actions()
        }.foregroundStyle(TripStyle.ink).buttonStyle(.plain).padding(.horizontal, 12)
            .frame(minHeight: 56).background(TripStyle.background)
    }
}
