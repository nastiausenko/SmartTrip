import SwiftUI

struct PackingListGenerationCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.title3).foregroundStyle(TripStyle.blue)
                Text("Generate packing list with AI").font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .foregroundStyle(colorScheme == .dark ? Color.primary : TripStyle.ink)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(colorScheme == .dark ? Color(uiColor: .secondarySystemGroupedBackground) : .white,
                        in: RoundedRectangle(cornerRadius: 20))
        }.buttonStyle(.plain)
    }
}
