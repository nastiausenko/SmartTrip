import SwiftUI

struct PlaceCategoryFilter: View {
    @Binding var selection: Set<PlaceCategory>

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                PlaceFilterChip(
                    title: L10n.text("All"),
                    isSelected: selection.isEmpty,
                ) {
                    selection.removeAll()
                }

                ForEach(PlaceCategory.allCases) { category in
                    PlaceFilterChip(
                        title: category.title,
                        isSelected: selection.contains(category),
                    ) {
                        selection = [category]
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}
