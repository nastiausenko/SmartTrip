import SwiftUI

struct PlaceCard: View {
    let name: String
    let address: String?
    let category: PlaceCategory

    var photoQuery: PlaceEnrichmentQuery? = nil

    var distance: Double? = nil
    var distanceReference: String = "city center"
    var priority: PlacePriority? = nil
    var tags: [String] = []

    var isSaved = false
    var isSelected = false

    var onAdd: (() -> Void)? = nil
    var onOpen: (() -> Void)? = nil
    var onPriorityChange: ((PlacePriority) -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            categoryImage

            VStack(alignment: .leading, spacing: 5) {
                Text(name)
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
            in: RoundedRectangle(cornerRadius: 20)
        )
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(isSelected ? TripStyle.blue : .clear, lineWidth: 2) }
    }

    private var categoryImage: some View {
        RoundedRectangle(cornerRadius: 16)
            .fill(TripStyle.panel)
            .frame(width: 76, height: 76)
            .overlay {
                Image(systemName: category.systemImage)
                    .font(.system(size: 29, weight: .light))
                    .foregroundStyle(TripStyle.blue)
            }
            .commonsPhoto(photoQuery)
            .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var trailingAction: some View {
        if let onAdd {
            Button(action: onAdd) {
                Image(
                    systemName: isSaved ? "checkmark.circle.fill" : "plus.circle"
                )
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(TripStyle.blue)
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(isSaved)
            .accessibilityLabel(
                isSaved ? "Already saved" : "Save place"
            )
        } else if let onOpen {
            Button(action: onOpen) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TripStyle.secondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit place")
        }
    }

    @ViewBuilder
    private func priorityBadge(
        _ priority: PlacePriority
    ) -> some View {
        if let onPriorityChange {
            Menu {
                ForEach(PlacePriority.allCases) { option in
                    Button {
                        onPriorityChange(option)
                    } label: {
                        Label(
                            option.title,
                            systemImage: option == priority
                                ? "checkmark"
                                : option.systemImage
                        )
                    }
                }
            } label: {
                PlacePriorityBadge(priority: priority)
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
            unit: UnitLength.meters
        )

        let formatted = measurement.formatted(
            .measurement(
                width: .abbreviated,
                usage: .road
            )
        )

        return "\(formatted) from \(distanceReference)"
    }
}
