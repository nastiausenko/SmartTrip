import SwiftUI

struct ChecklistForm: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: Checklist
    let onSave: (Checklist) throws -> Void
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $draft.name)
                TextField("Description", text: $draft.description, axis: .vertical)
                Picker("Type", selection: $draft.type) {
                    ForEach(ChecklistType.allCases) { type in Label(type.title, systemImage: type.icon).tag(type) }
                }
            }
            .navigationTitle("Checklist")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(TripStyle.background)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do { try onSave(draft); dismiss() } catch { self.error = error.localizedDescription }
                    }.disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("Couldn't save checklist", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { }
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
                    TextField("Item name", text: $draft.name)
                    TextField("Category", text: $draft.category)
                    Toggle("Quantity", isOn: Binding(get: { draft.quantity != nil }, set: { draft.quantity = $0 ? 1 : nil }))
                    if let quantity = draft.quantity {
                        Stepper("Quantity: \(quantity)", value: Binding(get: { draft.quantity ?? 1 }, set: { draft.quantity = $0 }), in: 1...Int.max)
                    }
                    TextField("Note", text: $draft.note, axis: .vertical)
                }
                Section("Applies to") {
                    Toggle("General", isOn: Binding(get: { draft.isGeneral }, set: {
                        draft.isGeneral = $0
                        if $0 { draft.destinationIDs = [] }
                    }))
                    if !draft.isGeneral {
                        ForEach(destinations) { destination in
                            Toggle(destination.name, isOn: Binding(get: { draft.destinationIDs.contains(destination.id) }, set: { selected in
                                if selected { draft.destinationIDs.append(destination.id) }
                                else { draft.destinationIDs.removeAll { $0 == destination.id } }
                            }))
                        }
                        if draft.destinationIDs.isEmpty {
                            Text(allowsDetachedScope ? "Destination removed" : "Choose at least one destination").foregroundStyle(TripStyle.secondary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TripStyle.background)
            .navigationTitle("Checklist item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do { try onSave(draft); dismiss() } catch { self.error = error.localizedDescription }
                    }.disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || (!draft.isGeneral && draft.destinationIDs.isEmpty && !allowsDetachedScope))
                }
            }
            .alert("Couldn't save item", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { }
            } message: { Text(error ?? "") }
        }.tint(TripStyle.blue)
    }
}
