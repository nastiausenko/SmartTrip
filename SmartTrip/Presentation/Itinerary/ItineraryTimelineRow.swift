import SwiftUI

struct ItineraryTimelineRow: View {
    let item: ItineraryItem
    let category: PlaceCategory?
    let isLast: Bool
    var badges: [String] = []
    private let formatting = ItineraryViewModel()
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Circle().stroke(TripStyle.blue, lineWidth: 2).frame(width: 12, height: 12)
                .frame(width: 14)
            Image(systemName: category?.systemImage ?? "calendar").font(.system(size: 22))
                .foregroundStyle(TripStyle.blue)
                .frame(width: 42, height: 48).background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(category?.title ?? L10n.text("Custom activity")).font(.caption)
                    .foregroundStyle(TripStyle.secondary)
                if item.startMinute != nil || item.durationMinutes != nil {
                    HStack(spacing: 10) {
                        if let minute = item.startMinute {
                            Label(formatting.startTime(minute), systemImage: "clock")
                        }
                        if let duration = item.durationMinutes {
                            Text(formatting.duration(duration))
                        }
                    }.font(.caption).foregroundStyle(TripStyle.secondary)
                }
                ForEach(badges, id: \.self) { Text($0).font(.caption.weight(.semibold)).foregroundStyle(TripStyle.blue)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(alignment: .leading) {
            if !isLast {
                GeometryReader { geometry in
                    Path { path in
                        path.move(to: CGPoint(x: 7, y: geometry.size.height / 2 + 8))
                        path.addLine(to: CGPoint(x: 7, y: geometry.size.height + 8))
                    }
                    .stroke(TripStyle.blue.opacity(0.25), lineWidth: 2)
                }
            }
        }
    }
}
