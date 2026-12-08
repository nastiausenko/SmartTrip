import SwiftUI

struct PlaceCategoryFilter: View {
    @Binding var selection: Set<PlaceCategory>

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                PlaceFilterChip(
                    title: "All",
                    isSelected: selection.isEmpty
                ) {
                    selection.removeAll()
                }

                ForEach(PlaceCategory.allCases) { category in
                    PlaceFilterChip(
                        title: category.title,
                        isSelected: selection.contains(category)
                    ) {
                        toggle(category)
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func toggle(_ category: PlaceCategory) {
        if selection.contains(category) {
            selection.remove(category)
        } else {
            selection.insert(category)
        }
    }
}
