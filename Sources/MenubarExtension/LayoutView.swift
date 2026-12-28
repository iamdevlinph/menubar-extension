import SwiftUI

@MainActor
struct LayoutView: View {
    @ObservedObject var bar: BarController

    var body: some View {
        VStack(spacing: 14) {
            if bar.pane != .layout {
                Button { bar.arrange() } label: {
                    Label("Menu Bar Layout", systemImage: "chevron.left")
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            switch bar.pane {
            case .layout:
                if bar.trusted {
                    EditorPane(bar: bar)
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
                SettingsPane(bar: bar, shortcut: bar.shortcuts, login: bar.login).frame(maxWidth: 560)
            case .about:
                AboutView(updates: bar.updates)
            }
            if let message = bar.warning, bar.pane == .settings {
                Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.horizontal, 24).padding(.vertical, 16)
            .frame(minWidth: 560, maxWidth: .infinity, minHeight: 330, maxHeight: .infinity)
    }
}

@MainActor
private struct EditorPane: View {
    @ObservedObject var bar: BarController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if bar.moving {
                    Text("Checking the new position…")
                } else if let message = bar.warning {
                    Text(message)
                } else if !bar.correctlyPlaced && !bar.scanning {
                    Text("The chevron is out of reach. Click Restore Controls.")
                } else {
                    Text("Drag between rows. Icons to the right of the chevron stay visible.")
                }
            }
            .foregroundStyle(.secondary)
            .lineLimit(2).help(bar.warning ?? "")
            .frame(minHeight: 30, alignment: .leading)
            LayoutRows(bar: bar)
                .task { await bar.watchMenuBar() }
            HStack {
                Toggle("Use menu bar icons", isOn: Binding(get: { bar.useMenuBarIcons }, set: { bar.setMenuBarIcons($0) }))
                    .help("Use Screen Recording to capture individual menu bar icons in memory.")
                if bar.needsRecordingAccess {
                    Button("Allow Screen Recording…") { bar.openRecordingSettings() }.buttonStyle(.link)
                } else if !bar.useMenuBarIcons {
                    Text("Requires Screen Recording").foregroundStyle(.secondary)
                }
            }.font(.callout)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button { bar.manualRefresh() } label: {
                    Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }
                .help("Refresh icons").disabled(bar.scanning)
                Menu("More") {
                    Button("Restore Controls") { bar.restoreControls() }
                    Button("Keep Visible") { bar.keepVisible() }
                    Divider()
                    Button("Settings…") { bar.settings() }
                    Button("About Menubar Extension") { bar.about() }
                    Divider()
                    Button("Quit Menubar Extension") { bar.quit() }
                }.fixedSize()
                if !bar.correctlyPlaced && !bar.scanning && !bar.moving {
                    Button("Restore Controls") { bar.restoreControls() }
                }
                Spacer()
                Button("Show Tray") { bar.showTray() }
                Button("Done") { bar.done() }.keyboardShortcut(.defaultAction)
                    .disabled(!bar.correctlyPlaced)
            }.disabled(bar.moving || bar.folding)
        }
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
                Toggle(isOn: Binding(get: { bar.useMenuBarIcons }, set: { bar.setMenuBarIcons($0) })) {
                    Text("Use menu bar icons")
                    Text("Screen Recording access lets the app capture individual menu bar icons in memory. App artwork is used when unavailable.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if bar.needsRecordingAccess {
                    Button("Allow in Screen Recording…") { bar.openRecordingSettings() }
                }
                Toggle(isOn: Binding(get: { login.isRegistered }, set: { login.setEnabled($0) })) {
                    Text("Start at login")
                    Text(login.message ?? "Start quietly in the menu bar when you sign in.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if login.requiresApproval {
                    Button("Allow in Login Items…") { login.openLoginItems() }
                }
                if bar.updates.isConfigured {
                    Toggle("Automatically check for and install updates",
                           isOn: Binding(get: { bar.automaticallyUpdates }, set: { bar.setAutomaticUpdates($0) }))
                }
            }
        }.formStyle(.grouped).toggleStyle(.switch)
    }
}
