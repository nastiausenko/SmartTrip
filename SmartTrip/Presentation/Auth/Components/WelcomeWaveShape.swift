import SwiftUI

struct WelcomeWaveShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height

        var path = Path()

        path.move(to: CGPoint(x: 0, y: 28))

        path.addCurve(
            to: CGPoint(x: w * 0.48, y: 30),
            control1: CGPoint(x: w * 0.18, y: 0),
            control2: CGPoint(x: w * 0.30, y: 30),
        )

        path.addCurve(
            to: CGPoint(x: w, y: 10),
            control1: CGPoint(x: w * 0.68, y: 30),
            control2: CGPoint(x: w * 0.86, y: 0),
        )

        path.addLine(to: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: 0, y: h))
        path.closeSubpath()

        return path
    }
}
