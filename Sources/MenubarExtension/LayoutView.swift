import SwiftUI
import ServiceManagement

@MainActor
struct LayoutView: View {
    @ObservedObject var bar: BarController

    var body: some View {
        VStack(spacing: 15) {
            Picker("View", selection: Binding(get: { bar.pane }, set: bar.select)) {
                Label("Layout", systemImage: "square.grid.2x2").tag(Pane.layout)
                Label("Settings", systemImage: "gearshape").tag(Pane.settings)
                Label("About", systemImage: "info.circle").tag(Pane.about)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            .disabled(bar.moving)
            switch bar.pane {
            case .layout:
                if bar.trusted {
                    Text("Drag to rearrange or click to switch groups. You can also ⌘-drag original icons across │ in the menu bar.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    IconBoard(bar: bar, editing: true)
                    HStack(spacing: 10) {
                        Button("Refresh") { bar.manualRefresh() }.disabled(bar.scanning)
                        Button("Use Menu Bar Order") { bar.nativeOrder() }.disabled(bar.layout.order.isEmpty)
                        if bar.scanning || bar.moving { ProgressView().controlSize(.small) }
                        Spacer()
                        Button("Keep Visible") { bar.keepVisible() }
                            .help("Leave all original icons visible")
                        Button("Done") { bar.done() }.keyboardShortcut(.defaultAction)
                            .disabled(!bar.correctlyPlaced || bar.folding)
                    }.disabled(bar.moving)
                    if !bar.correctlyPlaced && !bar.scanning && !bar.moving {
                        Text("Place │ to the left of the arrow in the same menu bar.").foregroundStyle(.secondary)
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
                SettingsPane(bar: bar, shortcut: bar.shortcuts)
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
                Toggle("Open at login", isOn: Binding(
                    get: { bar.login == .enabled || bar.login == .requiresApproval }, set: bar.setLogin))
                if bar.login == .requiresApproval {
                    Button("Allow in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
                Toggle("Show names in the tray", isOn: $bar.names)
                if bar.updates.isConfigured {
                    Toggle("Automatically check for and install updates",
                           isOn: Binding(get: { bar.automaticallyUpdates }, set: bar.setAutomaticUpdates))
                }
            }
        }.formStyle(.grouped).toggleStyle(.switch)
    }
}
