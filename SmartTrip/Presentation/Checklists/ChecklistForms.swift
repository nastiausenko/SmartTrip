import SwiftUI

struct ChecklistForm: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: Checklist
    let onSave: (Checklist) throws -> Void
    @State private var error: String?
    private let isPackingList: Bool

    init(draft: Checklist, onSave: @escaping (Checklist) throws -> Void) {
        _draft = State(initialValue: draft)
        self.onSave = onSave
        isPackingList = draft.type == .packing
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(L10n.text("Name"), text: $draft.name)
                TextField(L10n.text("Description"), text: $draft.description, axis: .vertical)
                Picker(L10n.text("Type"), selection: $draft.type) {
                    ForEach(ChecklistType.allCases) { type in Label(type.title, systemImage: type.icon).tag(type) }
                }.disabled(isPackingList)
            }
            .navigationTitle(L10n.text("Checklist"))
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(TripStyle.background)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L10n.text("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("Save")) {
                        do { try onSave(draft); dismiss() } catch { self.error = L10n.error(error) }
                    }.disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert(
                L10n.text("Couldn't save checklist"),
                isPresented: Binding(get: { error != nil }, set: {
                    if !$0 {
                        error = nil
                    }
                }),
            ) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }.tint(TripStyle.blue)
    }
}

struct ChecklistItemForm: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: ChecklistItem
    let destinations: [DestinationPlan]
    let onSave: (ChecklistItem) throws -> Void
    private let allowsDetachedScope: Bool
    @State private var error: String?

    init(draft: ChecklistItem, destinations: [DestinationPlan], onSave: @escaping (ChecklistItem) throws -> Void) {
        _draft = State(initialValue: draft)
        self.destinations = destinations
        self.onSave = onSave
        allowsDetachedScope = !draft.isGeneral && draft.destinationIDs.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L10n.text("Item name"), text: $draft.name)
                    TextField(L10n.text("Category"), text: $draft.category)
                    Toggle(
                        L10n.text("Quantity"),
                        isOn: Binding(get: { draft.quantity != nil }, set: { draft.quantity = $0 ? 1 : nil }),
                    )
                    if let quantity = draft.quantity {
                        Stepper(
                            L10n.format("Quantity: %@", String(describing: quantity)),
                            value: Binding(get: { draft.quantity ?? 1 }, set: { draft.quantity = $0 }),
                            in: 1 ... Int.max,
                        )
                    }
                    TextField(L10n.text("Note"), text: $draft.note, axis: .vertical)
                }
                Section(L10n.text("Applies to")) {
                    Toggle(L10n.text("General"), isOn: Binding(get: { draft.isGeneral }, set: {
                        draft.isGeneral = $0
                        if $0 {
                            draft.destinationIDs = []
                        }
                    }))
                    if !draft.isGeneral {
                        ForEach(destinations) { destination in
                            Toggle(
                                isOn: Binding(get: { draft.destinationIDs.contains(destination.id) }, set: { selected in
                                    if selected {
                                        draft.destinationIDs.append(destination.id)
                                    } else {
                                        draft.destinationIDs.removeAll { $0 == destination.id }
                                    }
                                }),
                            ) {
                                GeographicName(query: .destinationName(destination))
                            }
                        }
                        if draft.destinationIDs.isEmpty {
                            Text(
                                allowsDetachedScope ? L10n.text("Destination removed") : L10n
                                    .text("Choose at least one destination"),
                            ).foregroundStyle(TripStyle.secondary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TripStyle.background)
            .navigationTitle(L10n.text("Checklist item"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L10n.text("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("Save")) {
                        do { try onSave(draft); dismiss() } catch { self.error = L10n.error(error) }
                    }.disabled(
                        draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || (!draft.isGeneral && draft.destinationIDs.isEmpty && !allowsDetachedScope),
                    )
                }
            }
            .alert(
                L10n.text("Couldn't save item"),
                isPresented: Binding(get: { error != nil }, set: {
                    if !$0 {
                        error = nil
                    }
                }),
            ) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }.tint(TripStyle.blue)
    }
}
