import SwiftUI

struct SearchDropdown<Suggestions: View>: ViewModifier {
    let isPresented: Bool
    @ViewBuilder let suggestions: () -> Suggestions

    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            GeometryReader { field in
                if isPresented {
                    suggestions()
                        .frame(width: field.size.width, alignment: .leading)
                        .offset(y: field.size.height + 4)
                }
            }
        }
    }
}
