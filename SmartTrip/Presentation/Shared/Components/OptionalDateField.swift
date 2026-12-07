import SwiftUI

struct OptionalDateField: View {
    let title: String
    @Binding var date: Date?
    var earliestDate: Date = .distantPast

    init(_ title: String, date: Binding<Date?>, earliestDate: Date = .distantPast) {
        self.title = title
        _date = date
        self.earliestDate = earliestDate
    }

    var body: some View {
        let defaultDate = max(Calendar.current.startOfDay(for: Date()), earliestDate)
        let selection = Binding<Date>(get: { date ?? defaultDate }, set: { date = $0 })
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(TripStyle.ink)
            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 19))
                    .foregroundStyle(TripStyle.blue)
                if date == nil {
                    Button("Set date") { date = defaultDate }
                        .font(.system(size: 13))
                        .accessibilityLabel("Set \(title.lowercased())")
                } else {
                    DatePicker(title, selection: selection, in: earliestDate..., displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .font(.system(size: 13))
                    Button { date = nil } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                    }
                    .accessibilityLabel("Clear \(title.lowercased())")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 14))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
