import SwiftUI

struct OptionalDateField: View {
    let title: String
    @Binding var date: Date?
    var earliestDate: Date
    var latestDate: Date
    @Environment(\.calendar) private var calendar
    @State private var showingPicker = false
    @State private var proposedDate = Date()

    init(_ title: String, date: Binding<Date?>, earliestDate: Date = .distantPast, latestDate: Date = .distantFuture) {
        self.title = title
        _date = date
        self.earliestDate = earliestDate
        self.latestDate = latestDate
    }

    private var lower: Date { calendar.startOfDay(for: earliestDate) }
    private var upper: Date { calendar.startOfDay(for: latestDate) }
    private var hasValidRange: Bool { lower <= upper }
    private var isOutsideRange: Bool {
        date.map { let day = calendar.startOfDay(for: $0); return day < lower || day > upper } ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15)).foregroundStyle(TripStyle.ink)
            HStack(spacing: 6) {
                Image(systemName: "calendar").font(.system(size: 19)).foregroundStyle(TripStyle.blue)
                Button {
                    proposedDate = min(max(calendar.startOfDay(for: date ?? Date()), lower), upper)
                    showingPicker = true
                } label: {
                    if let date {
                        Text(date, format: .dateTime.day().month().year())
                    } else {
                        Text(L10n.text("Set date"))
                    }
                }
                .disabled(!hasValidRange).font(.system(size: 13))
                .accessibilityLabel(L10n.format("Change %@", String(describing: title.lowercased())))
                if date != nil {
                    Button { date = nil } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(TripStyle.blue) }
                        .accessibilityLabel(L10n.format("Clear %@", String(describing: title.lowercased())))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 14)).tripShadow()
            if !hasValidRange || isOutsideRange {
                Text(hasValidRange ? L10n.text("Outside allowed dates") : L10n.text("Resolve conflicting dates first"))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showingPicker) {
            NavigationStack {
                VStack {
                    if hasValidRange {
                        DatePicker(title, selection: $proposedDate, in: lower ... upper, displayedComponents: .date)
                            .datePickerStyle(.graphical).padding()
                    }
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(L10n.text("Cancel")) { showingPicker = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.text("Set date")) { date = proposedDate; showingPicker = false }
                            .disabled(!hasValidRange)
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}
