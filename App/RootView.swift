import RaySignKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preference.refreshesOnLaunch) private var refreshesOnLaunch = true

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            HomeView()
                .tabItem { Label("Home", systemImage: "house") }
                .tag(AppTab.home)
            SignView()
                .tabItem { Label("Sign", systemImage: "signature") }
                .tag(AppTab.sign)
            SourcesView()
                .tabItem { Label("Sources", systemImage: "square.stack.3d.up") }
                .tag(AppTab.sources)
            UpdatesView()
                .tabItem { Label("Updates", systemImage: "arrow.triangle.2.circlepath") }
                .badge(model.updates.updates.count)
                .tag(AppTab.updates)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .minimizesTabBarOnScroll()
        .sensoryFeedback(.selection, trigger: model.tab)
        .sheet(isPresented: $model.showsLibrary) { LibraryView() }
        .sheet(item: $model.pendingCertificate) { ImportCertificateView(file: $0) }
        .sheet(item: $model.pendingSource) { AddSourceView(text: $0.text) }
        .noticeAlert(isActive: !model.showsLibrary)
        .onOpenURL { model.open($0) }
        .task {
            await model.signing.removeLeftovers()
            if refreshesOnLaunch { await model.sources.refreshAll() }
        }
    }
}

extension View {
    /// Shows `AppModel.notice`. An alert can't appear from behind a sheet, so the library sheet has its own.
    func noticeAlert(isActive: Bool = true) -> some View { modifier(NoticeAlert(isActive: isActive)) }
}

private struct NoticeAlert: ViewModifier {
    @Environment(AppModel.self) private var model
    let isActive: Bool

    func body(content: Content) -> some View {
        content.alert(
            model.notice?.title ?? "",
            isPresented: Binding(get: { isActive && model.notice != nil }, set: { if !$0, isActive { model.notice = nil } }),
            presenting: model.notice
        ) { _ in Button("OK") {} } message: { Text($0.message) }
    }
}
