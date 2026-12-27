import SwiftUI

struct AppearanceView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preference.appearance) private var appearance = Appearance.system
    @AppStorage(Preference.showsDescriptions) private var showsDescriptions = false
    @State private var usesDarkIcon = UIApplication.shared.alternateIconName != nil

    var body: some View {
        @Bindable var theme = Theme.shared
        Form {
            Group {
                Section("Mode") {
                    Picker("Mode", selection: $appearance) { ForEach(Appearance.allCases) { Text($0.title) } }.pickerStyle(.segmented)
                }
                Section("Accent color") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 68))], spacing: Space.medium) {
                        ForEach(Theme.presets) { preset in
                            Button { theme.accent = preset.light } label: { Swatch(preset: preset, isSelected: theme.accent == preset.light) }
                                .accessibilityAddTraits(theme.accent == preset.light ? .isSelected : [])
                        }
                    }
                    .buttonStyle(PressableStyle())
                    .padding(.vertical, Space.small)
                    ColorPicker("Custom color", selection: Binding(get: { theme.color }, set: { theme.accent = $0.hex }), supportsOpacity: false)
                }
                if Self.hasDarkIcon {
                    Section("App icon") {
                        Picker("App icon", selection: $usesDarkIcon) {
                            Text("Orange").tag(false)
                            Text("Dark").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section {
                    Toggle(isOn: $showsDescriptions) { Label("Descriptions in sources", systemImage: "text.alignleft") }
                    NavigationLink { TabOrderView() } label: { Label("Tab order", systemImage: "dock.rectangle") }
                } footer: { Text("Descriptions show the first lines of what a source says about each app.") }
            }
            .blurredRows()
        }
        .blurredScreen()
        .sensoryFeedback(.selection, trigger: theme.accent)
        .onChange(of: usesDarkIcon) { _, isDark in setIcon(isDark ? Self.darkIcon : nil) }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static let darkIcon = "icon-dark"
    /// Only builds made with xtool contain it as a file. Xcode's have it in the asset catalog, where iOS chooses it by itself.
    private static let hasDarkIcon = UIApplication.shared.supportsAlternateIcons && Bundle.main.url(forResource: "AppIconDark60x60@2x", withExtension: "png") != nil

    private func setIcon(_ name: String?) {
        guard UIApplication.shared.alternateIconName != name else { return }
        Task {
            do { try await UIApplication.shared.setAlternateIconName(name) } catch {
                usesDarkIcon = UIApplication.shared.alternateIconName != nil
                model.report("The icon wasn't changed", error)
            }
        }
    }
}

private struct Swatch: View {
    let preset: Theme.Preset
    let isSelected: Bool

    var body: some View {
        let color = Theme.color(preset.light)
        VStack(spacing: Space.small) {
            Circle().fill(color.gradient).frame(width: 40, height: 40)
                .padding(Space.tiny)
                .overlay { if isSelected { Circle().strokeBorder(color, lineWidth: 2) } }
            Text(preset.name).font(.caption).foregroundStyle(isSelected ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }
}

private struct TabOrderView: View {
    @AppStorage(Preference.tabOrder) private var tabOrder = ""

    var body: some View {
        let tabs = AppTab.ordered(by: tabOrder)
        List {
            Section {
                ForEach(tabs) { Label($0.title, systemImage: $0.symbol) }
                    .onMove { source, destination in
                        var moved = tabs
                        moved.move(fromOffsets: source, toOffset: destination)
                        tabOrder = moved.map(\.rawValue).joined(separator: ",")
                    }
            } footer: { Text("Drag the tabs into the order you want in the tab bar.") }
            .blurredRows()
        }
        .blurredScreen()
        // Shows the drag handles right away.
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Tab order")
        .navigationBarTitleDisplayMode(.inline)
    }
}
