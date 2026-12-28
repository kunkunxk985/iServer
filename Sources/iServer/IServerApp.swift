import SwiftUI

/// The main window publishes its selection while the split view is visible.
private struct SelectedTabKey: FocusedValueKey {
    typealias Value = Binding<ContentView.Tab>
}

/// Settings' save action, published by `SettingsView` while it is on
/// screen, so ⌘S lives in the File menu instead of a hidden button.
/// `isEnabled` mirrors the unsaved-changes state.
struct SettingsSaveCommand {
    var isEnabled: Bool
    var save: () -> Void
}

private struct SettingsSaveKey: FocusedValueKey {
    typealias Value = SettingsSaveCommand
}

extension FocusedValues {
    var selectedTab: Binding<ContentView.Tab>? {
        get { self[SelectedTabKey.self] }
        set { self[SelectedTabKey.self] = newValue }
    }

    var settingsSave: SettingsSaveCommand? {
        get { self[SettingsSaveKey.self] }
        set { self[SettingsSaveKey.self] = newValue }
    }
}

@main
struct IServerApp: App {
    static let mainWindowID = "main"

    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(MenuBarPreference.key) private var showMenuBar = true

    var body: some Scene {
        Window("iServer", id: Self.mainWindowID) {
            AppRootView()
                .environment(model)
                .frame(minWidth: 930, minHeight: 630)
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        // Returning to the window is exactly when stale numbers are
                        // most misleading, so top up if the snapshot has aged out.
                        Task { await model.refreshIfStale() }
                        model.startAutoRefresh()
                    case .background:
                        // The menu bar item keeps showing the numbers after the
                        // window is gone, so it keeps polling; without it, rest.
                        if !showMenuBar {
                            model.stopAutoRefresh()
                        }
                    default:
                        break
                    }
                }
        }
        .defaultSize(width: 1160, height: 760)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            IServerCommands(model: model)
        }

        MenuBarExtra(isInserted: $showMenuBar) {
            MenuBarPanel()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct IServerCommands: Commands {
    let model: AppModel
    @FocusedBinding(\.selectedTab) private var selectedTab
    @FocusedValue(\.settingsSave) private var settingsSave

    private var canNavigate: Bool {
        selectedTab != nil && model.inspectedClientID == nil
    }

    var body: some Commands {
        CommandGroup(after: .saveItem) {
            Button("保存设置") { settingsSave?.save() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(settingsSave?.isEnabled != true)
        }
        CommandGroup(after: .toolbar) {
            Button("刷新") { Task { await model.load() } }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!canNavigate || model.loading)
            Button("快速跳转…") { model.showQuickSwitcher.toggle() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(!canNavigate)
            Button("查找客户端…") {
                if selectedTab != .clients { model.resetClientList() }
                selectedTab = .clients
                model.showQuickSwitcher = false
                model.focusClientSearchCount += 1
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(!canNavigate)
            // ⌘C copies the subscription only when a client is open and no
            // text field owns the selection. Disabled, the shortcut falls
            // through to the field.
            Button("复制订阅链接") { Task { await model.copyInspectedSubscriptionLink() } }
                .keyboardShortcut("c", modifiers: .command)
                .disabled(model.inspectedClientID == nil || model.suppressesSubscriptionCopy)
            Divider()
            pageButton(.overview, shortcut: "1")
            pageButton(.vps, shortcut: "2")
            pageButton(.clients, shortcut: "3")
        }
        CommandGroup(replacing: .appSettings) {
            Button("设置…") {
                model.showQuickSwitcher = false
                selectedTab = .settings
            }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(!canNavigate)
        }
    }

    @ViewBuilder
    private func pageButton(_ tab: ContentView.Tab, shortcut: KeyEquivalent) -> some View {
        Button {
            model.showQuickSwitcher = false
            if tab == .clients { model.resetClientList() }
            selectedTab = tab
        } label: {
            if selectedTab == tab {
                Label(tab.title, systemImage: "checkmark")
            } else {
                Text(tab.title)
            }
        }
        .keyboardShortcut(shortcut, modifiers: .command)
        .disabled(!canNavigate)
    }
}
