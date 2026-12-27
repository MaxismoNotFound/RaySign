import SwiftUI

/// A fan of glass rays with light inside, like the beam of the iOS flashlight. The lit share shows
/// `value`. A finger bends the light: down makes it reach further, sideways makes the beam wider, and
/// the rays closest to the finger shine brightest.
struct LightRays: View {
    let value: Double
    let symbol: String
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var finger: CGPoint?
    @State private var shown = 0.0

    private static let height: CGFloat = 230

    var body: some View {
        GeometryReader { proxy in
            let beam = Beam(finger: finger, in: proxy.size)
            Rays(value: shown, beam: beam, tint: tint)
                .animation(reduceMotion ? nil : .interactiveSpring(response: 0.35, dampingFraction: 0.7), value: finger)
                .overlay(alignment: .top) {
                    Image(systemName: symbol).font(.title3).foregroundStyle(tint)
                        .frame(width: Beam.lamp, height: Beam.lamp)
                        .glassSurface(in: Circle())
                }
                .contentShape(.rect)
                .gesture(DragGesture().updating($finger) { drag, finger, _ in finger = drag.location })
                .sensoryFeedback(.selection, trigger: beam.nearestRay)
        }
        .frame(height: Self.height)
        .onAppear { light(value) }
        .onChange(of: value) { light(value) }
        .accessibilityHidden(true)
    }

    private func light(_ value: Double) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.9)) { shown = value }
    }
}

/// The same fan as a picture for a toolbar button, because toolbars reliably show only pictures and text.
struct LightRaysIcon: View {
    let value: Double
    let tint: Color

    @Environment(\.self) private var environment

    var body: some View {
        // The picture can't follow light and dark by itself, so it gets the color of the moment.
        let renderer = ImageRenderer(content: SmallRays(value: value, tint: Color(tint.resolve(in: environment))))
        let _ = renderer.scale = environment.displayScale
        if let image = renderer.uiImage { Image(uiImage: image).renderingMode(.original) }
    }
}

private struct SmallRays: View {
    let value: Double
    let tint: Color

    private static let rays = 7, spread = 1.9, lamp: CGFloat = 7

    var body: some View {
        ZStack(alignment: .top) {
            Circle().fill(tint).frame(width: Self.lamp, height: Self.lamp)
            ForEach(0..<Self.rays, id: \.self) { index in
                let angle = (Double(index) / Double(Self.rays - 1) - 0.5) * Self.spread
                let lit = min(max(value * Double(Self.rays) - Double(index), 0), 1)
                Ray(angle: angle, halfWidth: Self.spread / Double(Self.rays - 1) * 0.36, start: 6, end: 18, lamp: Self.lamp)
                    .fill(tint.opacity(0.25 + 0.75 * lit))
            }
        }
        .frame(width: 30, height: 22)
    }
}

/// Where the light goes. Angles are in radians: 0 is straight down, negative is left.
private struct Beam {
    static let lamp: CGFloat = 44
    static let rays = 11

    var aim = 0.0
    var spread = 1.9
    var reach = 0.8
    /// 1 while a finger is down, otherwise 0.
    var focus = 0.0

    init(finger: CGPoint?, in size: CGSize) {
        guard let finger, size.width > 0, size.height > 0 else { return }
        let x = finger.x - size.width / 2, y = max(finger.y - Self.lamp / 2, 1)
        spread = 0.9 + 1.5 * min(abs(x) / (size.width / 2), 1)
        aim = min(max(atan2(x, y), -spread / 2), spread / 2)
        reach = 0.45 + 0.55 * min(y / size.height, 1)
        focus = 1
    }

    func angle(_ index: Int) -> Double { (Double(index) / Double(Self.rays - 1) - 0.5) * spread }

    var nearestRay: Int? { focus == 0 ? nil : Int(((aim / spread + 0.5) * Double(Self.rays - 1)).rounded()) }
}

private struct Rays: View, Animatable {
    var value: Double
    var beam: Beam
    let tint: Color

    nonisolated var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, AnimatablePair<Double, Double>>> {
        get { .init(.init(value, beam.aim), .init(beam.spread, .init(beam.reach, beam.focus))) }
        set {
            value = newValue.first.first
            beam.aim = newValue.first.second
            beam.spread = newValue.second.first
            beam.reach = newValue.second.second.first
            beam.focus = newValue.second.second.second
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(0..<Beam.rays, id: \.self) { index in
                    let ray = ray(index, in: proxy.size)
                    ray.shape
                        .fill(RadialGradient(colors: [tint.opacity(ray.light), tint.opacity(ray.light * 0.15)], center: .top, startRadius: 0, endRadius: ray.shape.end))
                        .blur(radius: 9)
                }
                glass(proxy.size)
            }
        }
    }

    @ViewBuilder private func glass(_ size: CGSize) -> some View {
        let rays = ZStack {
            ForEach(0..<Beam.rays, id: \.self) { index in
                let ray = ray(index, in: size)
                Color.clear.glassSurface(in: ray.shape, tint: tint.opacity(ray.light * 0.45))
            }
        }
        if #available(iOS 26, *) { GlassEffectContainer(spacing: 0) { rays } } else { rays.opacity(0.6) }
    }

    private func ray(_ index: Int, in size: CGSize) -> (shape: Ray, light: Double) {
        let angle = beam.angle(index)
        // Each ray lights up over its own step, so the edge glides instead of jumping.
        let lit = min(max(value * Double(Beam.rays) - Double(index), 0), 1)
        let near = beam.focus * exp(-pow((angle - beam.aim) / 0.25, 2))
        let down = size.height - Beam.lamp / 2, sideways = size.width / 2 / max(abs(sin(angle)), 0.01)
        let end = min(down, sideways) * min(beam.reach + 0.3 * near, 1)
        let shape = Ray(angle: angle, halfWidth: beam.spread / Double(Beam.rays - 1) * 0.36, start: Beam.lamp / 2 + 10, end: end)
        return (shape, lit * min(0.3 + 0.4 * beam.reach + 0.4 * near, 1))
    }
}

/// One wedge with a round tip. It starts at the lamp in the middle of the top edge.
private struct Ray: Shape {
    let angle: Double
    /// Also an angle, so the ray gets wider with its length.
    let halfWidth: Double
    let start: CGFloat
    let end: CGFloat
    var lamp = Beam.lamp

    func path(in rect: CGRect) -> Path {
        func point(_ distance: CGFloat, _ side: Double) -> CGPoint {
            CGPoint(x: rect.midX + sin(angle + side * halfWidth) * distance, y: rect.minY + lamp / 2 + cos(angle + side * halfWidth) * distance)
        }
        // The tip bulges past the corners, so they sit back by that much.
        let corner = max(end - end * halfWidth, start)
        return Path { path in
            path.move(to: point(start, -1))
            path.addLine(to: point(corner, -1))
            path.addQuadCurve(to: point(corner, 1), control: point(2 * end - corner, 0))
            path.addLine(to: point(start, 1))
            path.closeSubpath()
        }
    }
}
