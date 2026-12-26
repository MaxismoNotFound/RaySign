import SwiftUI

/// Liquid Glass on iOS 26, system materials before it. Bars, sheets and menus get glass from the
/// system; these helpers are only for RaySign's own floating controls.
extension View {
    @ViewBuilder
    func glassSurface(in shape: some Shape, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    @ViewBuilder
    func primaryActionStyle() -> some View {
        if #available(iOS 26, *) { buttonStyle(.glassProminent) } else { buttonStyle(.borderedProminent) }
    }

    @ViewBuilder
    func secondaryActionStyle() -> some View {
        if #available(iOS 26, *) { buttonStyle(.glass) } else { buttonStyle(.bordered) }
    }

    @ViewBuilder
    func minimizesTabBarOnScroll() -> some View {
        if #available(iOS 26, *) { tabBarMinimizeBehavior(.onScrollDown) } else { self }
    }

    /// A control that floats above scrolling content, with a soft edge where iOS supports it.
    @ViewBuilder
    func floatingBar(@ViewBuilder _ content: () -> some View) -> some View {
        if #available(iOS 26, *) {
            safeAreaBar(edge: .bottom) { content().padding(.horizontal, Space.large).padding(.vertical, Space.small) }
        } else {
            safeAreaInset(edge: .bottom) {
                content().padding(.horizontal, Space.large).padding(.vertical, Space.medium).frame(maxWidth: .infinity).background(.bar)
            }
        }
    }
}

enum Space {
    static let tiny: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 20
    static let huge: CGFloat = 32
}
