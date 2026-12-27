import SwiftUI

/// RaySign's movements. Reduce Motion leaves only the fades.
extension View {
    /// Animates every change that comes with a new `value`, such as rows that appear or move.
    func animates(_ value: some Equatable) -> some View { modifier(Animates(value: value)) }

    /// Rises into place when it first appears, later for a higher `index`. Rows of lazy containers forget that they
    /// did, so these need `isNew`.
    func entrance(_ index: Int = 0, isNew: Bool = true) -> some View { modifier(Entrance(index: index, isNew: isNew)) }

    /// Lets the symbols inside bounce once when they appear.
    func bouncesOnAppear() -> some View { modifier(BouncesOnAppear()) }

    /// Grows and shrinks slowly while RaySign waits for something.
    func breathes(_ isActive: Bool) -> some View { modifier(Breathes(isActive: isActive)) }

    /// Cards of a horizontal row step back at the edges of the screen.
    func recedesAtEdges() -> some View { modifier(RecedesAtEdges()) }

    /// Marks the navigation stack in which `zoomSource` and `zooms(from:)` find each other.
    func zoomScope() -> some View { modifier(ZoomScope()) }
    func zoomSource(_ id: some Hashable) -> some View { modifier(ZoomSource(id: id)) }
    /// The page grows out of the view marked with the same `id`, as in the App Store. Needs iOS 18.
    func zooms(from id: some Hashable) -> some View { modifier(ZoomsFrom(id: id)) }
}

/// Large cards give way under the finger.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.4), value: configuration.isPressed)
    }
}

private struct Animates<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Value

    func body(content: Content) -> some View { content.animation(reduceMotion ? nil : .smooth, value: value) }
}

private struct Entrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    let isNew: Bool
    @State private var hasAppeared = false

    func body(content: Content) -> some View {
        let isShown = hasAppeared || !isNew
        content
            .opacity(isShown ? 1 : 0)
            .offset(y: isShown || reduceMotion ? 0 : 24)
            .scaleEffect(isShown || reduceMotion ? 1 : 0.96)
            .onAppear {
                withAnimation(.spring(duration: 0.55, bounce: 0.25).delay(Double(min(index, 6)) * 0.07)) { hasAppeared = true }
            }
    }
}

private struct BouncesOnAppear: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var count = 0

    func body(content: Content) -> some View {
        content.symbolEffect(.bounce, value: count).onAppear { if !reduceMotion { count += 1 } }
    }
}

private struct Breathes: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isActive: Bool

    func body(content: Content) -> some View {
        if isActive, !reduceMotion {
            content.phaseAnimator([1, 1.07]) { $0.scaleEffect($1) } animation: { _ in .easeInOut(duration: 0.9) }
        } else {
            content
        }
    }
}

private struct RecedesAtEdges: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let scale = reduceMotion ? 1 : 0.93
        content.scrollTransition(axis: .horizontal) { card, phase in
            // Shrinking toward the middle card keeps the visible edge in place.
            card.scaleEffect(phase.isIdentity ? 1 : scale, anchor: phase == .topLeading ? .trailing : .leading).opacity(phase.isIdentity ? 1 : 0.7)
        }
    }
}

// MARK: Zoom

private struct ZoomKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

private extension EnvironmentValues {
    var zoom: Namespace.ID? {
        get { self[ZoomKey.self] }
        set { self[ZoomKey.self] = newValue }
    }
}

private struct ZoomScope: ViewModifier {
    @Namespace private var namespace

    func body(content: Content) -> some View { content.environment(\.zoom, namespace) }
}

private struct ZoomSource<ID: Hashable>: ViewModifier {
    @Environment(\.zoom) private var zoom
    let id: ID

    func body(content: Content) -> some View {
        if #available(iOS 18, *), let zoom { content.matchedTransitionSource(id: id, in: zoom) } else { content }
    }
}

private struct ZoomsFrom<ID: Hashable>: ViewModifier {
    @Environment(\.zoom) private var zoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: ID

    func body(content: Content) -> some View {
        if #available(iOS 18, *), let zoom, !reduceMotion { content.navigationTransition(.zoom(sourceID: id, in: zoom)) } else { content }
    }
}
