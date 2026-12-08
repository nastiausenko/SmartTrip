import SwiftUI

struct DestinationCard: View {
    let destination: DestinationPlan
    let number: Int
    var onOpen: (() -> Void)?
    var onEdit: (() -> Void)?
    var onRemove: (() -> Void)?
    var onMoveUp: (() -> Void)?
    var onMoveDown: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            if let onEdit {
                if onRemove != nil || onMoveUp != nil || onMoveDown != nil {
                    Button(action: onEdit) { content }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit \(destination.name)")
                    actionsMenu(onEdit: onEdit)
                } else {
                    if let onOpen { Button(action: onOpen) { content }.buttonStyle(.plain) }
                    else { content }
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 19))
                            .foregroundStyle(TripStyle.blue)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Edit \(destination.name)")
                }
            } else {
                content
            }
        }
        .padding(12)
        .background(.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 22))
    }

    private func actionsMenu(onEdit: @escaping () -> Void) -> some View {
        Menu {
            Button("Edit", systemImage: "pencil", action: onEdit)
            if let onMoveUp { Button("Move up", systemImage: "arrow.up", action: onMoveUp) }
            if let onMoveDown { Button("Move down", systemImage: "arrow.down", action: onMoveDown) }
            if let onRemove {
                Button("Remove", systemImage: "trash", role: .destructive, action: onRemove)
            }
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 19))
                .foregroundStyle(TripStyle.secondary)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Actions for \(destination.name)")
    }

    private var content: some View {
        HStack(spacing: 12) {
            Text(number.formatted())
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(TripStyle.blue, in: Circle())

            coverPhoto
                .frame(width: 68, height: 68)
                .commonsPhoto(.destination(destination))
                .clipShape(RoundedRectangle(cornerRadius: 13))


            VStack(alignment: .leading, spacing: 5) {
                Text(destination.name)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(TripStyle.ink)
                    .lineLimit(1)

                if let country = destination.country, !country.isEmpty {
                    Text(country)
                        .font(.system(size: 14))
                        .lineLimit(1)
                }

                Label(dateText, systemImage: "calendar")
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(TripStyle.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

        }
        .accessibilityElement(children: .combine)
    }

    private var coverPhoto: some View {
        Group {
            if let name = destination.coverAssetName {
                Image(name)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    TripStyle.panel
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(TripStyle.blue)
                }
            }
        }
    }

    private var dateText: String {
        if let arrival = destination.arrivalDate, let departure = destination.departureDate {
            return "\(arrival.formatted(.dateTime.day().month(.abbreviated))) – \(departure.formatted(.dateTime.day().month(.abbreviated)))"
        } else if let arrival = destination.arrivalDate {
            return arrival.formatted(.dateTime.day().month(.abbreviated))
        } else if let departure = destination.departureDate {
            return departure.formatted(.dateTime.day().month(.abbreviated))
        } else {
            return "Dates not set"
        }
    }
}
