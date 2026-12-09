import SwiftUI

struct TripSegmentedControl<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    var shadow: TripStyle.Shadow = .surface
    let title: (Value) -> String
    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                Button { withAnimation(.easeInOut(duration: 0.2)) { selection = option } } label: {
                    Text(title(option)).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selection == option ? .white : TripStyle.secondary)
                        .frame(maxWidth: .infinity).frame(height: 42)
                        .background(selection == option ? TripStyle.blue : .clear, in: Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }.padding(4).background(TripStyle.panel, in: Capsule())
        .tripShadow(shadow)
    }
}
