import SwiftUI

/// RaySign's signature shape: a fan of rays that light up from left to right. It shows how much of a
/// certificate's life is left, and fills with the measured progress while signing.
struct RayDial<Center: View>: View {
    let value: Double
    var tint: Color = .accentColor
    @ViewBuilder let center: Center

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Rays(value: value, tint: tint)
            .animation(reduceMotion ? nil : .smooth(duration: 0.7), value: value)
            .aspectRatio(1.55, contentMode: .fit)
            .overlay(alignment: .bottom) { center.padding(.bottom, Space.tiny) }
    }
}

private struct Rays: View, Animatable {
    var value: Double
    let tint: Color

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    private static let count = 49
    private static let spread = Angle.degrees(212)

    var body: some View {
        Canvas { context, size in
            let origin = CGPoint(x: size.width / 2, y: size.height * 0.80)
            let outer = min(size.width / 2, size.height * 0.80) - 2
            let width = max(2, outer * 0.022)
            for index in 0..<Self.count {
                let position = Double(index) / Double(Self.count - 1)
                let angle = -.pi / 2 - Self.spread.radians / 2 + Self.spread.radians * position
                // Each ray lights up over its own step, so the edge glides instead of jumping.
                let lit = min(max(value * Double(Self.count) - Double(index), 0), 1)
                let isMajor = index % 8 == 0
                let inner = outer * (isMajor ? 0.66 : 0.74) - outer * 0.06 * lit
                let direction = CGPoint(x: cos(angle), y: sin(angle))
                var ray = Path()
                ray.move(to: CGPoint(x: origin.x + direction.x * inner, y: origin.y + direction.y * inner))
                ray.addLine(to: CGPoint(x: origin.x + direction.x * outer, y: origin.y + direction.y * outer))
                let style = StrokeStyle(lineWidth: width, lineCap: .round)
                context.stroke(ray, with: .style(.quaternary), style: style)
                if lit > 0 { context.stroke(ray, with: .color(tint.opacity(lit * (0.55 + 0.45 * position))), style: style) }
            }
        }
        .accessibilityHidden(true)
    }
}
