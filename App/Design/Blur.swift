import SwiftUI

/// RaySign's blurred surfaces. The app icons and pictures on a screen shine through behind it, each from
/// its own place, and rows, cards and sheets blur what is behind them. iOS makes them solid when Reduce
/// Transparency is on.
extension View {
    /// For the content of every screen, inside its navigation stack.
    func blurredScreen() -> some View { modifier(BlurredScreen()) }

    /// For the sections of a list. Sections that shouldn't look like a card stay outside.
    func blurredRows() -> some View { listRowBackground(Frost()) }

    /// A card outside of lists.
    func blurredCard() -> some View {
        padding(Space.large)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { Frost().clipShape(.rect(cornerRadius: 24)) }
    }

    /// For the content of a sheet, which then blurs the screen it covers.
    func blurredSheet() -> some View {
        // Its icons must not shine on the screen below.
        environment(nil as Backdrop?).environment(\.isInBlurredSheet, true).presentationBackground(.thinMaterial)
    }

    /// Lets this picture shine through behind its screen, once there is one.
    func shines(_ image: UIImage?) -> some View { modifier(Shines(image: image)) }
}

/// The surface of rows and cards. The color keeps them visible where nothing shines behind them.
struct Frost: View {
    var body: some View {
        Rectangle().fill(.ultraThinMaterial).overlay(Color(.secondarySystemGroupedBackground).opacity(0.5))
    }
}

private struct BlurredSheetKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var isInBlurredSheet: Bool {
        get { self[BlurredSheetKey.self] }
        set { self[BlurredSheetKey.self] = newValue }
    }
}

/// The pictures that are on a screen now, and where.
@MainActor @Observable
private final class Backdrop {
    struct Light: Identifiable, Equatable {
        let id: ObjectIdentifier
        let image: UIImage
        /// Relative to the glow.
        let frame: CGRect
        let opacity: Double
    }

    private(set) var lights: [Light] = []
    @ObservationIgnored var markers: [Marker] = []

    /// Reads where the pictures are at this moment of any animation. SwiftUI only knows where they end up,
    /// and reports a row of a list as gone long after it has faded out.
    func update(in glow: UIView) {
        let controller = sequence(first: glow as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        let isMoving = controller?.transitionCoordinator != nil
        let lights = markers.compactMap { $0.light(in: glow, isMoving: isMoving) }
        if lights != self.lights { self.lights = lights }
    }
}

private struct Shines: ViewModifier {
    @Environment(Backdrop.self) private var backdrop: Backdrop?
    let image: UIImage?

    func body(content: Content) -> some View {
        content.background { if let backdrop, let image { MarkerView(image: image, backdrop: backdrop) } }
    }
}

private struct MarkerView: UIViewRepresentable {
    let image: UIImage
    let backdrop: Backdrop

    func makeUIView(context: Context) -> Marker { Marker(image: image, backdrop: backdrop) }
    func updateUIView(_ marker: Marker, context: Context) { marker.image = image }
}

/// An invisible view behind a picture, which tells where the picture is.
private final class Marker: UIView {
    var image: UIImage
    private let backdrop: Backdrop
    private var opacity = 0.0

    init(image: UIImage, backdrop: Backdrop) {
        self.image = image
        self.backdrop = backdrop
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not used in a storyboard") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        backdrop.markers.removeAll { $0 === self }
        if window != nil { backdrop.markers.append(self) }
    }

    /// Nil when nothing of the picture shows. A list keeps the views of removed rows, hidden, for later rows.
    /// `isMoving` is true while another page opens or closes on the screen.
    func light(in glow: UIView, isMoving: Bool) -> Backdrop.Light? {
        guard let layer = layer.presentation(), let target = glow.layer.presentation() else { return nil }
        let frame = layer.convert(layer.bounds, to: target)
        guard !frame.isEmpty, target.bounds.intersects(frame) else { return nil }
        // iOS hides the view that a page zooms out of and back into, until about a second after the zoom
        // looks finished. Its light must not go out that long, so during a transition none gets weaker.
        opacity = max(isMoving ? opacity : 0, shownOpacity(in: glow))
        // A list drops a row as soon as it leaves the screen, but its light reaches back onto it. So the light
        // fades with the part of the picture that is on the screen, and is out by then.
        let shown = target.bounds.intersection(frame)
        let share = shown.isNull ? 0 : shown.width * shown.height / (min(frame.width, target.bounds.width) * min(frame.height, target.bounds.height))
        let strength = opacity * share
        return strength < 0.01 ? nil : .init(id: ObjectIdentifier(self), image: image, frame: frame, opacity: strength)
    }

    private func shownOpacity(in glow: UIView) -> Double {
        var opacity = 1.0
        var ancestor: UIView? = self
        // What holds the glow too already fades or hides it, such as a page that is still opening.
        while let view = ancestor, !glow.isDescendant(of: view) {
            let shown = view.layer.presentation() ?? view.layer
            if shown.isHidden { return 0 }
            opacity *= Double(shown.opacity)
            ancestor = view.superview
        }
        return opacity
    }
}

/// Updates the backdrop for every frame while its screen shows.
private struct FrameClock: UIViewRepresentable {
    let backdrop: Backdrop

    func makeUIView(context: Context) -> Clock { Clock(backdrop: backdrop) }
    func updateUIView(_ clock: Clock, context: Context) {}

    final class Clock: UIView {
        private let backdrop: Backdrop
        private var link: CADisplayLink?

        init(backdrop: Backdrop) {
            self.backdrop = backdrop
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not used in a storyboard") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // The link keeps its target alive until it is stopped.
            link?.invalidate()
            link = nil
            guard window != nil else { return }
            // shortcut: also runs while nothing moves, pause it if it ever shows in the battery use
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }

        @objc private func tick() { backdrop.update(in: self) }
    }
}

private struct BlurredScreen: ViewModifier {
    @Environment(\.isInBlurredSheet) private var isInBlurredSheet
    @State private var backdrop = Backdrop()

    func body(content: Content) -> some View {
        let content = content.frame(maxWidth: .infinity, maxHeight: .infinity).scrollContentBackground(.hidden)
        if !isInBlurredSheet {
            content.environment(backdrop)
                .background { Glow(backdrop: backdrop).ignoresSafeArea() }
        } else if #available(iOS 18, *) {
            // Otherwise the navigation stack covers the sheet's own blur.
            content.containerBackground(.clear, for: .navigation)
        } else {
            content
        }
    }
}

private struct Glow: View {
    @Environment(\.colorScheme) private var colorScheme
    let backdrop: Backdrop

    /// How far a picture shines past its edges.
    static let reach: CGFloat = 30

    var body: some View {
        ZStack {
            // Takes all the space, so places in it are places in the stack.
            FrameClock(backdrop: backdrop)
            ZStack {
                ForEach(backdrop.lights) { light in
                    Image(uiImage: light.image).resizable()
                        .frame(width: light.frame.width + 2 * Self.reach, height: light.frame.height + 2 * Self.reach)
                        .position(x: light.frame.midX, y: light.frame.midY)
                        .opacity(light.opacity)
                        .transition(.identity)
                }
            }
            .saturation(1.4)
            .blur(radius: 30)
            .opacity(colorScheme == .dark ? 0.55 : 0.45)
        }
        // The places already follow the animations on the screen, and must not lag behind them.
        .transaction { $0.animation = nil }
        .background(Color(.systemGroupedBackground))
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
