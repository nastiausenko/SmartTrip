import SwiftUI

struct PlaceCard: View {
    let name: String
    let address: String?
    let category: PlaceCategory

    var distance: Double?
    var distanceReference: String = L10n.text("city center")
    var priority: PlacePriority?
    var tags: [String] = []

    var isSaved = false
    var isSelected = false

    var onOpen: (() -> Void)?
    var onAdd: (() -> Void)?
    var onPriorityChange: ((PlacePriority) -> Void)?

    var nameQuery: PlaceEnrichmentQuery?

    @State private var showsPriorityOptions = false

    var body: some View {
        if let onOpen {
            content.contentShape(Rectangle()).onTapGesture(perform: onOpen)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(alignment: .center, spacing: 14) {
            categoryImage

            VStack(alignment: .leading, spacing: 5) {
                Group {
                    if let nameQuery {
                        GeographicName(query: nameQuery)
                    } else {
                        Text(name)
                    }
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(TripStyle.ink)
                .fixedSize(horizontal: false, vertical: true)

                Text(category.title)
                    .font(.system(size: 13))
                    .foregroundStyle(TripStyle.secondary)

                if let address, !address.isEmpty {
                    Text(address)
                        .font(.system(size: 12))
                        .foregroundStyle(TripStyle.secondary)
                        .lineLimit(2)
                }

                if let distance {
                    Text(distanceText(distance))
                        .font(.system(size: 12))
                        .foregroundStyle(TripStyle.secondary)
                }

                if let priority {
                    priorityBadge(priority)
                }

                if !tags.isEmpty {
                    tagsView
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailingAction
        }
        .padding(14)
        .background(
            isSelected ? TripStyle.panel : Color.white,
            in: RoundedRectangle(cornerRadius: 20),
        )
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(isSelected ? TripStyle.blue : .clear, lineWidth: 2) }
        .tripShadow()
    }

    private var categoryImage: some View {
        Image(systemName: category.systemImage).font(.title2).foregroundStyle(TripStyle.blue)
            .frame(width: 44, height: 52).background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var trailingAction: some View {
        if let onAdd {
            Button(action: onAdd) {
                Image(
                    systemName: isSaved ? "checkmark.circle.fill" : "plus.circle",
                )
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(TripStyle.blue)
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(isSaved)
            .accessibilityLabel(
                isSaved ? L10n.text("Already saved") : L10n.text("Save place"),
            )
        } else if let onOpen {
            Button(action: onOpen) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TripStyle.secondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text("Edit place"))
        }
    }

    @ViewBuilder
    private func priorityBadge(
        _ priority: PlacePriority,
    ) -> some View {
        if let onPriorityChange {
            Button {
                showsPriorityOptions = true
            } label: {
                PlacePriorityBadge(priority: priority)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showsPriorityOptions) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(PlacePriority.allCases) { option in
                        Button {
                            onPriorityChange(option)
                            showsPriorityOptions = false
                        } label: {
                            Label(option.title, systemImage: option == priority ? "checkmark" : option.systemImage)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(option.color)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .presentationCompactAdaptation(.popover)
            }
        } else {
            PlacePriorityBadge(priority: priority)
        }
    }

    private var tagsView: some View {
        Text(tags.joined(separator: " · "))
            .font(.system(size: 11))
            .foregroundStyle(TripStyle.secondary)
            .lineLimit(2)
    }

    private func distanceText(_ meters: Double) -> String {
        let measurement = Measurement(
            value: meters,
            unit: UnitLength.meters,
        )

        let formatted = measurement.formatted(
            .measurement(
                width: .abbreviated,
                usage: .road,
            ).locale(L10n.locale),
        )

        return L10n.format("%@ from %@", String(describing: formatted), String(describing: distanceReference))
    }
}
