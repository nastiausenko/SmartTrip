import SwiftUI

struct PlacePriorityBadge: View {
    let priority: PlacePriority

    var body: some View {
        Label(
            priority.title,
            systemImage: priority.systemImage,
        )
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(priority.color)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            priority.color.opacity(0.08),
            in: Capsule(),
        )
    }
}
