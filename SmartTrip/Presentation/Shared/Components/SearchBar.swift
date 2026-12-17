import SwiftUI

struct SearchBar: View {
    let placeholder: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding?
    var isLoading = false
    @FocusState private var internalFocus: Bool
    var background: Color = .white

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 21)).foregroundStyle(TripStyle.blue)
            TextField(placeholder, text: $text)
                .font(.system(size: 15)).autocorrectionDisabled()
                .textInputAutocapitalization(.words).submitLabel(.search)
                .focused(focus ?? $internalFocus)
            if isLoading {
                ProgressView().controlSize(.small)
            }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(TripStyle.secondary)
                }.buttonStyle(.plain).accessibilityLabel(L10n.text("Clear search"))
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
        .background(background, in: RoundedRectangle(cornerRadius: 16))
        .tripShadow()
    }
}
