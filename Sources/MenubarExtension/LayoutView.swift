import SwiftUI

@MainActor
struct LayoutView: View {
    @ObservedObject var bar: BarController

    var body: some View {
        VStack(spacing: 15) {
            Picker("View", selection: Binding(get: { bar.pane }, set: { bar.select($0) })) {
                Label("Arrange Icons", systemImage: "square.grid.2x2").tag(Pane.layout)
                Label("Settings", systemImage: "gearshape").tag(Pane.settings)
                Label("About", systemImage: "info.circle").tag(Pane.about)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            .disabled(bar.moving)
            switch bar.pane {
            case .layout:
                if bar.trusted {
                    VStack(spacing: 5) {
                        if bar.optionDragEnabled {
                            Text("Hold ⌥ Option and drag an icon down from the top of your screen.")
                                .font(.headline)
                        }
                        Text("Or click an icon below to switch groups. Drag to reorder the tray.")
                            .font(.callout).foregroundStyle(.secondary)
                        HStack {
                            Button("Show Tray") { bar.showTray() }
                            Button("Restore Controls") { bar.restoreControls() }
                                .help("Move this app’s arrow and divider near the clock. Review the groups before clicking Done.")
                            Menu("More") {
                                Button("Use Menu Bar Order") { bar.nativeOrder() }.disabled(bar.layout.order.isEmpty)
                                Button("Quit Menubar Extension") { bar.quit() }
                            }.fixedSize()
                        }.disabled(bar.moving || bar.folding)
                    }
                    IconBoard(bar: bar, editing: true)
                    HStack(spacing: 10) {
                        Button("Refresh") { bar.manualRefresh() }.disabled(bar.scanning)
                        if bar.moving { ProgressView().controlSize(.small) }
                        Spacer()
                        Button("Keep Visible") { bar.keepVisible() }
                            .help("Leave all original icons visible")
                        Button("Done") { bar.done() }.keyboardShortcut(.defaultAction)
                            .disabled(!bar.correctlyPlaced || bar.folding)
                    }.disabled(bar.moving)
                    if !bar.correctlyPlaced && !bar.scanning && !bar.moving {
                        Text("Can’t see the arrow? Use Restore Controls to place both controls near the clock.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    VStack(spacing: 13) {
                        Image(systemName: "accessibility").font(.system(size: 44)).foregroundStyle(Color.accentColor)
                        Text("Allow Accessibility").font(.title2.bold())
                        Text("Menubar Extension needs access to find menu bar items, move them when you ask and open their menus. Screen Recording isn’t required.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 386)
                        Button("Open Accessibility Settings…") {
                            Access.request()
                            Access.openSettings()
                        }.buttonStyle(.borderedProminent)
                        Button("Check Again") { bar.manualRefresh() }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .settings:
                SettingsPane(bar: bar, shortcut: bar.shortcuts, login: bar.login)
            case .about:
                AboutView(updates: bar.updates)
            }
            if let message = bar.warning, bar.pane != .about {
                Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(20).frame(minWidth: 490, minHeight: 380)
    }
}

@MainActor
private struct SettingsPane: View {
    @ObservedObject var bar: BarController
    @ObservedObject var shortcut: ShortcutController
    @ObservedObject var login: LoginItem
    var body: some View {
        Form {
            Section("Keyboard shortcut") {
                LabeledContent("Show or hide extension") {
                    Button(shortcut.recording ? "Press keys…" : shortcut.binding?.display ?? "Record…") {
                        shortcut.record()
                    }.frame(minWidth: 84)
                    Button { shortcut.change(nil) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).help("Clear shortcut").disabled(shortcut.binding == nil)
                }
                HStack {
                    Text(shortcut.message ?? "Click the shortcut to record. Esc cancels.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Use Default") { shortcut.change(.standard) }.buttonStyle(.link)
                }
            }
            Section("General") {
                Toggle(isOn: Binding(get: { login.isRegistered }, set: { login.setEnabled($0) })) {
                    Text("Start at login")
                    Text(login.message ?? "Start quietly in the menu bar when you sign in.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if login.requiresApproval {
                    Button("Allow in Login Items…") { login.openLoginItems() }
                }
                Toggle("Show names in the tray", isOn: $bar.names)
                Toggle("Option-drag from the menu bar", isOn: $bar.optionDragEnabled)
                if bar.updates.isConfigured {
                    Toggle("Automatically check for and install updates",
                           isOn: Binding(get: { bar.automaticallyUpdates }, set: { bar.setAutomaticUpdates($0) }))
                }
            }
        }.formStyle(.grouped).toggleStyle(.switch)
    }
}
