import SwiftUI

struct GenerationProgressView: View {
    let title: String
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.regular)
                .tint(TripStyle.blue)
                .frame(width: 28, height: 28)
                .clipped()
                .accessibilityLabel(Text(title))

            Text(title)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button(L10n.text("Cancel generation"), action: onCancel)
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
    }
}
