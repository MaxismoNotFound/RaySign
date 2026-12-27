import RaySignKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preference.refreshesOnLaunch) private var refreshesOnLaunch = true
    @AppStorage(Preference.tabOrder) private var tabOrder = ""

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            // Search isn't the system's search tab: on iOS 26 that one collapses the tab bar.
            ForEach(AppTab.ordered(by: tabOrder)) { tab in
                screen(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .badge(tab == .updates ? model.updates.updates.count + (model.selfUpdater.update == nil ? 0 : 1) : 0)
                    .tag(tab)
            }
        }
        .keepsTabBarExpanded()
        .sensoryFeedback(.selection, trigger: model.tab)
        .sheet(isPresented: $model.showsSigning) { SignView() }
        .prompts(isActive: !model.showsSigning)
        // Here and not in the scene, so a new accent color updates everything at once.
        .tint(.ray)
        .onOpenURL { model.open($0) }
        .task {
            await model.signing.removeLeftovers()
            if refreshesOnLaunch { await model.checkForUpdates() }
        }
    }

    @ViewBuilder private func screen(_ tab: AppTab) -> some View {
        switch tab {
        case .home: HomeView()
        case .library: LibraryView()
        case .updates: UpdatesView()
        case .search: SearchView()
        case .settings: SettingsView()
        }
    }
}

extension View {
    /// Shows what `AppModel` wants to tell or ask. Nothing can appear from behind a sheet, so the signing
    /// screen has its own.
    func prompts(isActive: Bool = true) -> some View { modifier(Prompts(isActive: isActive)) }
}

private struct Prompts: ViewModifier {
    @Environment(AppModel.self) private var model
    let isActive: Bool

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .alert(
                model.notice?.title ?? "",
                isPresented: Binding(get: { isActive && model.notice != nil }, set: { if !$0, isActive { model.notice = nil } }),
                presenting: model.notice
            ) { _ in Button("OK") {} } message: { Text($0.message) }
            .sheet(item: whileActive($model.pendingCertificate)) { ImportCertificateView($0) }
            .sheet(item: whileActive($model.pendingSource)) { AddSourceView(text: $0.text) }
            .sheet(item: whileActive($model.installRecord)) { record in
                if let app = record.signedApp { InstallView(record: record, app: app.metadata) }
            }
    }

    private func whileActive<Item>(_ item: Binding<Item?>) -> Binding<Item?> {
        Binding(get: { isActive ? item.wrappedValue : nil }, set: { if isActive { item.wrappedValue = $0 } })
    }
}
