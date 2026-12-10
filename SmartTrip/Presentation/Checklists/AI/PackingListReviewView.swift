import SwiftUI

struct PackingListReviewView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var model: PackingListGenerationViewModel
    let onDone: () -> Void
    @State private var repairing: ChecklistItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.draft?.items.isEmpty == true {
                    ContentUnavailableView(L10n.text("No new items needed"), systemImage: "checkmark.circle",
                                           description: Text(L10n.text("Your packing list already covers this context.")))
                }
                HStack {
                    Text(L10n.text("Select items for your draft.")).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        Button(L10n.text("Select all"), action: model.selectAll)
                        Button(L10n.text("Deselect all"), action: model.deselectAll)
                    } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
                        .accessibilityLabel(L10n.text("Item selection"))
                }
                if let message = model.saveError {
                    Label(message, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(.orange)
                }
                ForEach(model.categories, id: \.self) { category in
                    VStack(alignment: .leading, spacing: 14) {
                        Text(ChecklistPresentation.categoryTitle(category)).font(.headline)
                        let items = model.draft?.items.filter { $0.category == category } ?? []
                        ForEach(items) { item in
                            itemRow(item)
                            if model.invalidDestinationItemIDs.contains(item.id) {
                                HStack {
                                    Label(L10n.text("Destinations changed"), systemImage: "exclamationmark.triangle")
                                        .foregroundStyle(.orange)
                                    Spacer()
                                    Button(L10n.text("Fix destinations")) {
                                        var repair = item
                                        let ids = Set(model.currentDestinations.map(\.id))
                                        repair.destinationIDs = repair.destinationIDs.filter(ids.contains)
                                        repairing = repair
                                    }
                                }.font(.caption)
                            }
                            if item.id != items.last?.id {
                                Divider().padding(.leading, 36)
                            }
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        colorScheme == .dark ? Color(uiColor: .secondarySystemGroupedBackground) : .white,
                        in: RoundedRectangle(cornerRadius: 20),
                    ).tripShadow()
                }
            }.padding(20)
        }
        .background(colorScheme == .dark ? Color(uiColor: .systemGroupedBackground) : TripStyle.background)
        .navigationTitle(L10n.text("Review packing list"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.text("Done"), action: onDone) } }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if !model.invalidDestinationItemIDs.isDisjoint(with: model.selectedItemIDs) {
                    Text(L10n.text("Fix destinations or deselect the highlighted items.")).font(.caption)
                        .foregroundStyle(.orange)
                }
                Button { model.addSelectedItems() } label: {
                    HStack {
                        if model.isSaving {
                            ProgressView().tint(.white)
                        }
                        Text(L10n.format("Add selected items (%@)", String(describing: model.selectedItemIDs.count)))
                            .font(.headline)
                    }.frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .disabled(!model.canAddSelectedItems)
            }.padding(20).background(.bar)
        }
        .task { model.refreshDestinations() }
        .sheet(item: $repairing) { item in
            ChecklistItemForm(draft: item, destinations: model.currentDestinations, onSave: model.updateDraftItem)
        }
        .confirmationDialog(
            L10n.text("Create packing list?"),
            isPresented: $model.needsCreationConfirmation,
            titleVisibility: .visible,
        ) {
            Button(L10n.text("Create packing list and add items")) { model.addSelectedItems(createIfMissing: true) }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: { Text(L10n.text("This trip doesn't have a packing list. Create one for the selected items?")) }
    }

    private func itemRow(_ item: ChecklistItem) -> some View {
        let selected = model.selectedItemIDs.contains(item.id)
        return Button { model.toggleItem(item.id) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .font(.title3).foregroundStyle(selected ? TripStyle.blue : Color.secondary)
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        Text(item.name).font(.body).multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        if let quantity = item.quantity {
                            Text("×\(quantity)").font(.subheadline.weight(.medium)).monospacedDigit()
                        }
                    }
                    if !item.note.isEmpty {
                        Text(item.note).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                    if item.isGeneral {
                        Label(L10n.text("General"), systemImage: "globe").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(
                            model.currentDestinations
                                .filter { item.destinationIDs.contains($0.id) },
                        ) { destination in
                            Label { GeographicName(query: .destinationName(destination)) } icon: {
                                Image(systemName: "mappin")
                            }.font(.caption).foregroundStyle(TripStyle.blue)
                        }
                    }
                }
            }.foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.format(selected ? "Exclude %@" : "Include %@", item.name))
        .accessibilityValue(selected ? L10n.text("Selected for draft") : L10n.text("Not selected"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
