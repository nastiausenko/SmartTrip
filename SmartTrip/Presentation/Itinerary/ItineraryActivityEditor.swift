import SwiftUI

struct ItineraryActivityEditor: View {
    let tripID: UUID
    let destination: DestinationPlan
    let day: ItineraryDay
    let item: ItineraryItem?
    let repository: any ItineraryRepository
    let onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var hasTime = false
    @State private var time = Date()
    @State private var duration = ""
    @State private var error: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(L10n.text("Edit activity")).font(.title2.bold())
                    Text(item?.title ?? L10n.text("Activity")).font(.headline)
                    Toggle(L10n.text("Start time"), isOn: $hasTime)
                    if hasTime {
                        DatePicker(
                            L10n.text("Start time"),
                            selection: $time,
                            displayedComponents: .hourAndMinute,
                        )
                    }
                    TextField(L10n.text("Duration in minutes (optional)"), text: $duration).keyboardType(.numberPad)
                        .padding(16).background(
                            TripStyle.panel,
                            in: RoundedRectangle(cornerRadius: 16),
                        ).tripShadow()
                    if let error {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    }
                }.padding(24)
            }.background(TripStyle.background.ignoresSafeArea()).foregroundStyle(TripStyle.ink).tint(TripStyle.blue)
                .toolbar { Button(L10n.text("Cancel")) { dismiss() } }
                .safeAreaInset(edge: .bottom) {
                    Button(L10n.text("Save activity"), action: save).font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 54).background(
                            TripStyle.blue,
                            in: Capsule(),
                        ).tripShadow().padding(.horizontal, 24).padding(.vertical, 12).background(TripStyle.background)
                }
        }.onAppear {
            duration = item?.durationMinutes.map(String.init) ?? ""
            if let minute = item?.startMinute {
                hasTime = true; time = Calendar.current.date(
                    bySettingHour: minute / 60,
                    minute: minute % 60,
                    second: 0,
                    of: Date(),
                ) ?? Date()
            }
        }
    }

    private func save() {
        guard var value = item else {
            return
        }
        if !duration.isEmpty, Int(duration) == nil {
            error = L10n.text("Enter duration in whole minutes"); return
        }
        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        value.startMinute = hasTime ? (components.hour ?? 0) * 60 + (components.minute ?? 0) : nil
        value.durationMinutes = Int(duration)
        do { try repository.saveItineraryItem(value, day: day, tripID: tripID); onSave(); dismiss() }
        catch { self.error = L10n.error(error) }
    }
}

struct ItineraryNotesEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var notes: String
    let save: (String) throws -> Void
    @State private var error: String?
    var body: some View {
        NavigationStack {
            VStack {
                TextEditor(text: $notes).padding(12).scrollContentBackground(.hidden).background(
                    TripStyle.panel,
                    in: RoundedRectangle(cornerRadius: 16),
                ).tripShadow()
                if let error {
                    Text(error).foregroundStyle(.orange)
                }
                Button(L10n.text("Save notes")) {
                    do { try save(notes); dismiss() } catch { self.error = L10n.error(error) }
                }
                .font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 54).background(
                    TripStyle.blue,
                    in: Capsule(),
                ).tripShadow()
            }.padding(24).background(TripStyle.background).navigationTitle(L10n.text("Day notes"))
                .toolbar { Button(L10n.text("Cancel")) { dismiss() } }
        }
    }
}
