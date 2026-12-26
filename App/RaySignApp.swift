import RaySignKit
import SwiftUI

@main
struct RaySignApp: App {
    @State private var launch = Launch()
    @AppStorage(Preference.appearance) private var appearance = Appearance.system

    var body: some Scene {
        WindowGroup {
            Group {
                switch launch.state {
                case .ready(let model): RootView().environment(model)
                case .failed(let reason):
                    ContentUnavailableView("RaySign can't open its storage", systemImage: "externaldrive.badge.xmark", description: Text(reason))
                }
            }
            .tint(.ray)
            .preferredColorScheme(appearance.colorScheme)
        }
    }
}

@MainActor @Observable
private final class Launch {
    enum State {
        case ready(AppModel)
        case failed(String)
    }

    let state: State

    init() {
        // Alerts ignore SwiftUI's tint.
        UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = UIColor(.ray)
        do {
            #if RAYSIGN_UITEST
            state = .ready(try UITestSeed.model())
            #else
            state = .ready(AppModel(layout: try .standard()))
            #endif
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
