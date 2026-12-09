import SwiftUI

struct DestinationCard: View {
    let destination: DestinationPlan
    var displayName: String?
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
                        .accessibilityLabel(L10n.format("Edit %@", String(describing: destination.name)))
                    actionsMenu(onEdit: onEdit)
                } else {
                    if let onOpen {
                        Button(action: onOpen) { content }.buttonStyle(.plain)
                    } else {
                        content
                    }
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 19))
                            .foregroundStyle(TripStyle.blue)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L10n.format("Edit %@", String(describing: destination.name)))
                }
            } else {
                content
            }
        }
        .padding(12)
        .background(.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 22)).tripShadow()
    }

    private func actionsMenu(onEdit: @escaping () -> Void) -> some View {
        Menu {
            Button(L10n.text("Edit"), systemImage: "pencil", action: onEdit)
            if let onMoveUp {
                Button(L10n.text("Move up"), systemImage: "arrow.up", action: onMoveUp)
            }
            if let onMoveDown {
                Button(L10n.text("Move down"), systemImage: "arrow.down", action: onMoveDown)
            }
            if let onRemove {
                Button(L10n.text("Remove"), systemImage: "trash", role: .destructive, action: onRemove)
                    .foregroundStyle(.red).tint(.red)
            }
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 19))
                .foregroundStyle(TripStyle.secondary)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(L10n.format("Actions for %@", String(describing: destination.name)))
    }

    private var content: some View {
        HStack(spacing: 12) {
            Text(number.formatted(.number.locale(L10n.locale)))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(TripStyle.blue, in: Circle())

            Image(systemName: "mappin.and.ellipse").font(.title3).foregroundStyle(TripStyle.blue)

            VStack(alignment: .leading, spacing: 5) {
                GeographicName(query: .destinationName(destination))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(TripStyle.ink)
                    .lineLimit(1)

                if let country = destination.country, !country.isEmpty {
                    Text(L10n.countryName(country))
                        .font(.system(size: 14))
                        .lineLimit(1)
                }

                if destination.arrivalDate != nil || destination.departureDate != nil {
                    Label(dateText, systemImage: "calendar")
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(TripStyle.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var dateText: String {
        if let arrival = destination.arrivalDate, let departure = destination.departureDate {
            "\(arrival.formatted(.dateTime.day().month(.abbreviated).locale(L10n.locale))) – \(departure.formatted(.dateTime.day().month(.abbreviated).locale(L10n.locale)))"
        } else if let arrival = destination.arrivalDate {
            arrival.formatted(.dateTime.day().month(.abbreviated).locale(L10n.locale))
        } else if let departure = destination.departureDate {
            departure.formatted(.dateTime.day().month(.abbreviated).locale(L10n.locale))
        } else {
            L10n.text("Dates not set")
        }
    }
}
