import SwiftUI

struct PlacePriorityBadge: View {
    let priority: PlacePriority

    var body: some View {
        Label(
            priority.title,
            systemImage: priority.systemImage
        )
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(priority.color)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            priority.color.opacity(0.10),
            in: Capsule()
        )
    }
}
