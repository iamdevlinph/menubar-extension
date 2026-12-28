import AppKit
import BarCore
import Combine
import Sparkle
import SwiftUI

@main
struct MenubarExtension {
    @MainActor static func main() {
        let application = NSApplication.shared
        let controller = BarController(login: LoginItem())
        application.setActivationPolicy(.accessory)
        application.delegate = controller
        withExtendedLifetime(controller) { application.run() }
    }
}

enum Pane: String, CaseIterable { case layout = "Menu Bar Layout", settings = "Settings", about = "About" }

@MainActor
final class BarController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate, ObservableObject {
    private static let storageKey = "layout-v1"
    private var toggle: NSStatusItem!
    private var divider: NSStatusItem!
    private let popover = NSPopover()
    private var editor: NSWindow?
    private var trayPanel: NSPanel?
    private var repositioned = false
    private var checkControlsOnLaunch = false
    private var deferred: DispatchWorkItem?
    private var scanAgain = false
    private var generation = 0
    private var restoreOnClose = false
    private var dismissClick: TimeInterval?
    private var iconCache: [Owner: NSImage] = [:]
    private var captureTask: Task<Void, Never>?
    @Published private var artwork = MenuBarArtwork()
    @Published private(set) var useMenuBarIcons = UserDefaults.standard.bool(forKey: "useMenuBarIcons")
    @Published private(set) var needsRecordingAccess = false
    private var acting = false
    private var updater: SPUStandardUpdaterController?
    lazy var updates = UpdateAction(
        isConfigured: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
    ) { [weak self] in self?.updater?.checkForUpdates(nil) }
    let shortcuts = ShortcutController()

    @Published private(set) var trusted = Access.granted
    @Published private(set) var scanning = false
    @Published private(set) var folding = false
    @Published private(set) var folded = false
    @Published private(set) var moving = false
    @Published private(set) var items: [Extra] = []
    @Published private(set) var layout = BarCore.Layout()
    @Published private(set) var warning: String?
    let login: LoginItem
    @Published private(set) var automaticallyUpdates = false
    @Published private(set) var correctlyPlaced = false
    @Published private(set) var pane: Pane = .layout

    var row: [Extra] { layout.row(from: items) }
    var otherItems: [Extra] { items.filter { !layout.inRow($0.id) } }

    init(login: LoginItem, initialItems: [Extra] = [], initialLayout: BarCore.Layout = .init()) {
        self.login = login
        super.init()
        items = initialItems
        layout = initialLayout
    }

    #if DEBUG
    // The preview uses sample owners and never installs menu bar items.
    static func preview(items: [Extra], layout: BarCore.Layout, icons: [Owner: NSImage]) -> BarController {
        let bar = BarController(login: .preview, initialItems: items, initialLayout: layout)
        bar.iconCache = icons
        bar.trusted = true
        bar.correctlyPlaced = true
        return bar
    }
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        let loginLaunch = LoginItem.wasLaunchedAtLogin(NSAppleEventManager.shared().currentAppleEvent)
        checkControlsOnLaunch = !loginLaunch
        let saved = UserDefaults.standard.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(BarCore.Layout.self, from: $0) }
        if let saved { layout = saved }
        installItems()
        observeChanges()
        shortcuts.start { [weak self] in self?.toggleTray() }
        startUpdates()
        if !trusted || saved == nil {
            if !loginLaunch { arrange() }
        } else {
            folding = layout.folded
            rescanSoon()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        arrange()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        deferred?.cancel()
        shortcuts.stop()
        divider.length = NSStatusItem.squareLength
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    private func installItems(reset: Bool = false) {
        let offset = NSScreen.main.map { MenuBarRegion($0).dividerOffset } ?? 320
        // Don't relocate a previously folded group during an upgrade.
        if !layout.folded || reset {
            MenuBarControls.prepare(.standard, dividerOffset: reset ? min(300, offset) : offset, reset: reset)
        }
        // New status items extend leftwards. The permanent control stays on the right.
        toggle = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        toggle.autosaveName = MenuBarControls.arrow
        toggle.isVisible = true
        if let button = toggle.button {
            button.toolTip = "Menubar Extension · Right-click for settings"
            button.target = self
            button.action = #selector(statusClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateArrow(open: false)
        divider = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        divider.autosaveName = MenuBarControls.divider
        divider.isVisible = true
        divider.button?.target = self
        divider.button?.action = #selector(arrange)
        divider.button?.setAccessibilityLabel("Menubar Extension divider. Arrange menu bar items")
        divider.button?.toolTip = "Open Menu Bar Layout"
        showOriginals()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    func restoreControls() {
        guard !moving else { return }
        closeTray()
        restoreOnClose = false
        repositioned = true
        checkControlsOnLaunch = false
        showOriginals()
        layout.folded = false
        save()
        NSStatusBar.system.removeStatusItem(divider)
        NSStatusBar.system.removeStatusItem(toggle)
        installItems(reset: true)
        warning = "Look near the clock for the arrow and bold line. Review both groups before clicking Done."
        rescanSoon(delay: 0.5)
    }

    private func updateArrow(open: Bool) {
        guard let button = toggle.button else { return }
        let label = open ? "Hide extension tray" : "Show extension tray"
        if let image = NSImage(systemSymbolName: open ? "chevron.up" : "chevron.down", accessibilityDescription: label) {
            image.isTemplate = true
            button.image = image
        } else { button.title = open ? "⌃" : "⌄" }
        button.setAccessibilityLabel(label)
        button.highlight(open)
    }

    private func showOriginals() {
        generation += 1
        folding = false
        divider.length = NSStatusItem.squareLength
        divider.button?.title = ""
        divider.button?.imagePosition = .imageOnly
        divider.button?.image = MenuBarControls.marker()
        correctlyPlaced = false
        folded = false
    }

    private func boundary() -> Boundary? {
        guard !folded, let left = divider.button?.window?.frame,
              let right = toggle.button?.window?.frame, let primary = NSScreen.screens.first,
              let region = MenuBarRegion.region(for: divider), region == MenuBarRegion.region(for: toggle)
        else { return nil }
        return Boundary(
            divider: CGPoint(x: left.midX, y: primary.frame.maxY - left.midY),
            toggle: CGPoint(x: right.midX, y: primary.frame.maxY - right.midY),
            tolerance: max(12, NSStatusBar.system.thickness * 0.8)
        )
    }

    private func finishFolding(at edge: Boundary?) {
        folding = false
        guard trusted, edge?.safeToFold == true else {
            arrange()
            warning = "The menu bar controls are out of reach. Choose Restore Controls or Show Tray here."
            return
        }
        let largestWidth = NSScreen.screens.map { $0.frame.width }.max() ?? 0
        generation += 1
        divider.button?.image = nil
        divider.length = max(10_000, largestWidth + 1_000)
        folded = true
        layout.folded = true
        save()
        restoreOnClose = false
    }

    @objc func hideLeftSide() {
        guard !folded, trusted, !folding, !moving else { return }
        warning = nil
        folding = true
        refresh()
    }

    func done() {
        guard !moving else { return }
        if pane == .layout { restoreOnClose = trusted && correctlyPlaced }
        editor?.close()
    }

    @objc func keepVisible() {
        guard !moving else { return }
        restoreOnClose = false
        showOriginals()
        layout.folded = false
        save()
        editor?.close()
        closeTray()
        rescanSoon()
    }

    @objc private func statusClick() {
        let event = NSApp.currentEvent
        let dismissed = dismissClick
        dismissClick = nil
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            closeTray()
            showMenu()
        } else if let dismissed, let event, event.timestamp - dismissed < 0.6 {
            // A transient popover can close on mouse-down before this mouse-up.
            return
        } else { toggleTray() }
    }

    private func closeTray() {
        popover.performClose(nil)
        trayPanel?.orderOut(nil)
        trayPanel = nil
        if editor == nil { captureTask?.cancel() }
    }

    @objc func toggleTray() {
        if popover.isShown || trayPanel?.isVisible == true { closeTray() }
        else { showTray() }
    }

    func showTray() {
        guard !moving, !popover.isShown, trayPanel?.isVisible != true else { return }
        guard Access.granted else {
            refresh()
            arrange()
            return
        }
        refresh()
        let content = NSHostingController(rootView: RowView(bar: self))
        content.sizingOptions = [.preferredContentSize]
        if let button = toggle.button, MenuBarRegion.region(for: toggle) != nil {
            popover.contentViewController = content
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if popover.isShown { updateArrow(open: true); return }
            popover.contentViewController = nil
        }
        // The shortcut and window remain usable without an on-screen anchor.
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = "Extension tray"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.moveToActiveSpace]
        panel.contentViewController = content
        panel.setContentSize(content.view.fittingSize)
        if let screen = editor?.screen ?? NSScreen.main {
            panel.setFrameTopLeftPoint(CGPoint(x: screen.visibleFrame.maxX - panel.frame.width - 12,
                                               y: screen.visibleFrame.maxY - 6))
        }
        trayPanel = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func popoverWillClose(_ notification: Notification) {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown,
              let window = toggle.button?.window, window.frame.contains(NSEvent.mouseLocation) else { return }
        dismissClick = event.timestamp
    }

    func popoverDidClose(_ notification: Notification) {
        updateArrow(open: false)
        popover.contentViewController = nil
        if editor == nil { captureTask?.cancel() }
    }

    private func showMenu() {
        guard let button = toggle.button else { return }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "") {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        add("Show Extension", #selector(toggleTray))
        add("Menu Bar Layout…", #selector(arrange))
        if folded { add("Reveal Originals", #selector(keepVisible)) }
        else if trusted { add("Hide Left Side", #selector(hideLeftSide)) }
        add("Refresh Icons", #selector(manualRefresh))
        menu.addItem(.separator())
        add("Settings…", #selector(settings), key: ",")
        add("About Menubar Extension", #selector(about))
        if updates.isConfigured { add(updates.title, #selector(checkUpdates)) }
        menu.addItem(.separator())
        add("Quit Menubar Extension", #selector(quit), key: "q")
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -3), in: button)
    }

    @objc func quit() { NSApp.terminate(nil) }
    @objc func arrange() { select(.layout) }
    @objc func settings() { select(.settings) }
    @objc func about() { select(.about) }
    @objc private func checkUpdates() { updates.perform() }

    func select(_ name: Pane) {
        guard !moving else { return }
        closeTray()
        shortcuts.cancel()
        if name == .layout {
            if folded || folding {
                restoreOnClose = true
                showOriginals()
            }
            rescanSoon()
        } else if pane == .layout && editor != nil && restoreOnClose && !folded {
            hideLeftSide()
        }
        if name != .layout { captureTask?.cancel() }
        pane = name
        if editor == nil {
            let window = makeEditorWindow()
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("MenubarExtension.Preferences.Rows")
            editor = window
        }
        login.refresh()
        NSApp.activate()
        editor?.deminiaturize(nil)
        editor?.makeKeyAndOrderFront(nil)
    }

    func makeEditorWindow() -> NSWindow {
        let width = min(920, max(560, (NSScreen.main?.visibleFrame.width ?? 1024) - 64))
        let window = PreferencesWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 354),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false
        )
        window.title = "Menubar Extension"
        window.contentMinSize = NSSize(width: 560, height: 330)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentView = NSHostingView(rootView: LayoutView(bar: self))
        return window
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !moving }
    func windowDidBecomeKey(_ notification: Notification) {
        login.refresh()
        if !trusted || trusted != Access.granted { refresh() }
    }
    func windowDidResignKey(_ notification: Notification) { shortcuts.cancel() }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === editor else { return }
        shortcuts.cancel()
        editor = nil
        captureTask?.cancel()
        if !folded && !folding && restoreOnClose && trusted { hideLeftSide() }
        restoreOnClose = false
    }

    private func observeChanges() {
        let events = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            events.addObserver(self, selector: #selector(systemChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(controlMoved), name: NSWindow.didMoveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(becameActive), name: NSApplication.didBecomeActiveNotification, object: nil
        )
    }

    @objc private func becameActive(_ notification: Notification) {
        if useMenuBarIcons || !trusted || trusted != Access.granted { refresh() }
    }

    @objc private func controlMoved(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === divider.button?.window || window === toggle.button?.window else { return }
        guard !moving && !folded && !folding else { return }
        rescanSoon()
    }

    @objc private func systemChanged(_ notification: Notification) {
        if notification.name == NSWorkspace.didWakeNotification { shortcuts.activate() }
        rescanSoon(delay: 1.1)
    }

    @objc private func displayChanged(_ notification: Notification) {
        if folded {
            showOriginals()
            folding = true
        }
        rescanSoon(delay: 0.7)
    }

    private func rescanSoon(delay: TimeInterval = 0.28) {
        deferred?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.refresh() }
        deferred = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    @objc func manualRefresh() {
        warning = nil
        refresh()
    }

    func refresh() {
        let allowed = Access.granted
        if trusted != allowed { trusted = allowed }
        guard allowed else {
            if folded || folding { showOriginals() }
            if !items.isEmpty { items = [] }
            iconCache.removeAll()
            captureTask?.cancel()
            artwork = MenuBarArtwork()
            return
        }
        guard !moving else { return }
        guard !scanning else {
            scanAgain = true
            return
        }
        scanning = true
        let epoch = generation
        let apps = ExtrasScanner.owners()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let batch = ExtrasScanner.scan(apps)
            DispatchQueue.main.async { self?.receive(batch, epoch: epoch) }
        }
    }

    private func receive(_ batch: [Extra], epoch: Int) {
        scanning = false
        let repeatScan = scanAgain
        scanAgain = false
        guard !moving else { return }
        guard Access.granted, generation == epoch else { refresh(); return }
        let running = ExtrasScanner.owners()
        let updated = layout.reconcile(batch, previous: items, running: running)
        if updated != items { items = updated }
        let live = Set(items.map(\.owner))
        iconCache = iconCache.filter { live.contains($0.key) }
        refreshArtwork()
        let edge = boundary()
        if folded, let frame = toggle.button?.window?.frame, let screen = toggle.button?.window?.screen,
           let primary = NSScreen.screens.first {
            // A new app can start left of an already expanded spacer. Only
            // classify unambiguous offscreen arrivals, never an existing slot
            // whose coordinates are transiently missing while the tray is open.
            let newcomers = items.filter { extra in
                guard let center = extra.center, !layout.inRow(extra.id) else { return false }
                return center.x < screen.frame.minX &&
                    !NSScreen.screens.contains { $0.frame.contains(CGPoint(x: center.x, y: primary.frame.maxY - center.y)) }
            }
            if !newcomers.isEmpty {
                let anchor = Boundary(
                    divider: CGPoint(x: screen.frame.minX, y: primary.frame.maxY - frame.midY),
                    toggle: CGPoint(x: frame.midX, y: primary.frame.maxY - frame.midY),
                    tolerance: NSStatusBar.system.thickness * 0.8
                )
                layout.measure(newcomers, at: anchor)
                save()
            }
        }
        if !folded {
            let ready = edge?.safeToFold == true
            if checkControlsOnLaunch && !repeatScan {
                checkControlsOnLaunch = false
                if !ready && !folding && editor == nil { arrange() }
            }
            if !ready && !repositioned && !folding && !layout.folded && !repeatScan,
               editor?.isVisible == true, pane == .layout,
               let window = toggle.button?.window, let screen = window.screen,
               let right = screen.auxiliaryTopRightArea, window.frame.minX < right.minX {
                restoreControls()
                return
            }
            if correctlyPlaced != ready { correctlyPlaced = ready }
            if let edge, ready {
                var candidate = layout
                candidate.measure(items, at: edge)
                if candidate != layout {
                    layout = candidate
                    save()
                }
            }
        }
        if repeatScan { refresh() }
        else if folding { finishFolding(at: edge) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(layout) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    func move(_ item: Extra, to index: Int) {
        layout.move(item.id, to: index, among: items)
        save()
    }

    func nativeOrder() {
        layout.followMenuBar()
        save()
    }

    func forget(_ item: Extra) {
        guard !item.available else { return }
        items.removeAll { $0.id == item.id }
        layout.forget(item.id)
        save()
    }

    func setMenuBarIcons(_ enabled: Bool) {
        useMenuBarIcons = enabled
        UserDefaults.standard.set(enabled, forKey: "useMenuBarIcons")
        if enabled && !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        refreshArtwork()
    }

    private func refreshArtwork() {
        captureTask?.cancel()
        needsRecordingAccess = useMenuBarIcons && !CGPreflightScreenCaptureAccess()
        guard useMenuBarIcons, !needsRecordingAccess, Access.granted else {
            artwork = MenuBarArtwork()
            return
        }
        artwork.retain(items)
        let arranging = pane == .layout && editor?.isVisible == true
        guard arranging || popover.isShown || trayPanel?.isVisible == true else { return }
        let targets = arranging ? items : row
        captureTask = Task { [artwork] in
            var updated = artwork
            await updated.update(targets)
            guard !Task.isCancelled, Access.granted, CGPreflightScreenCaptureAccess() else { return }
            self.artwork = updated
        }
    }

    func image(for item: Extra) -> NSImage? {
        if let image = artwork.image(for: item) { return image }
        let owner = item.owner
        if let image = iconCache[owner] { return image }
        guard let app = NSRunningApplication(processIdentifier: owner.pid) else { return nil }
        if let image = app.icon, Artwork.hasPixels(image) {
            iconCache[owner] = image
            return image
        }
        if let path = app.bundleURL?.path {
            let image = NSWorkspace.shared.icon(forFile: path)
            if Artwork.hasPixels(image) {
                iconCache[owner] = image
                return image
            }
        }
        return nil
    }

    func open(_ item: Extra, contextMenu: Bool = false) {
        guard !acting, !moving else { return }
        guard Access.granted, ExtrasScanner.owners().contains(item.owner) else {
            warning = "This item changed. Refresh and try again."
            refresh()
            return
        }
        acting = true
        warning = nil
        closeTray()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = ExtrasScanner.open(item, contextMenu: contextMenu)
            DispatchQueue.main.async { self?.complete(result, for: item) }
        }
    }

    private func complete(_ result: ExtrasScanner.Outcome, for item: Extra) {
        acting = false
        switch result {
        case .opened: break
        case .uncertain:
            warning = "No confirmation from \(item.owner.name). Right-click the arrow to reveal originals."
        case .unsupported, .missing:
            arrange()
            warning = "\(item.owner.name) didn’t respond. Try the original icon in the menu bar."
        }
    }

}

@MainActor
private final class PreferencesWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

extension BarController: SPUStandardUserDriverDelegate {
    private func startUpdates() {
        guard updates.isConfigured else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil,
                                                       userDriverDelegate: self)
        updater = controller
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &updates.$canCheck)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .combineLatest(controller.updater.publisher(for: \.automaticallyDownloadsUpdates))
            .map { $0 && $1 }.assign(to: &$automaticallyUpdates)
    }

    func setAutomaticUpdates(_ enabled: Bool) {
        updater?.updater.automaticallyChecksForUpdates = enabled
        updater?.updater.automaticallyDownloadsUpdates = enabled
    }

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }
    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                               state: SPUUserUpdateState) {
        Task { @MainActor in updates.isReady = true }
    }
    nonisolated func standardUserDriverWillFinishUpdateSession() {
        Task { @MainActor in updates.isReady = false }
    }
}

extension BarController {
    /// Only the layout window can request a move. Tray order is local.
    /// Visible items always reflect the positions reported by macOS.
    func transfer(_ item: Extra, hidden: Bool, index: Int? = nil) {
        guard pane == .layout, editor?.isVisible == true, !folded, !folding, !moving, !acting,
              trusted, let live = items.first(where: { $0.id == item.id && $0.owner == item.owner }) else { return }
        let wasHidden = layout.inRow(item.id)
        let entries = hidden ? row : otherItems
        if wasHidden == hidden {
            guard let index, entries.indices.contains(index), entries[index].id != item.id else { return }
            if hidden { move(live, to: index); return }
        }
        warning = nil
        guard live.available else {
            warning = "\(item.title) is unavailable. Refresh to check again."
            refresh()
            return
        }
        let slot = hidden ? nil : index.map { VisibleSlot(in: entries, excluding: item.id, index: $0) }
        // An existing background scan may still describe the old placement.
        generation += 1
        moving = true
        Task { @MainActor in
            defer {
                moving = false
                refresh()
            }
            let owners = Array(Set([live.owner] + (slot?.neighbours.map(\.owner) ?? [])))
            var result = MoveResult.busy
            var attempts = MoveCheck()
            while attempts.beginAttempt() {
                for _ in 0..<10 where !ExtrasScanner.inputSettled {
                    try? await Task.sleep(for: .milliseconds(40))
                }
                guard pane == .layout, editor?.isKeyWindow == true, ExtrasScanner.inputSettled else {
                    warning = MoveResult.busy.message
                    return
                }
                guard Access.granted, ExtrasScanner.owners().contains(live.owner),
                      let edge = boundary(), edge.safeToFold, let frame = divider.button?.window,
                      let area = MenuBarRegion.region(for: divider), let screen = NSScreen.screens.first else {
                    warning = "Check Accessibility and the menu bar controls, then try again."
                    return
                }
                let width = frame.frame.width
                let id = Int64(frame.windowNumber)
                let strip = CGRect(x: area.strip.minX, y: screen.frame.maxY - area.strip.maxY,
                                   width: area.strip.width, height: area.strip.height)
                let outside = CGPoint(x: (NSScreen.screens.map { $0.frame.maxX }.max() ?? screen.frame.maxX) + 100, y: -100)
                result = await Task.detached {
                    ExtrasScanner.move(live, hidden: hidden, at: edge, dividerWidth: width,
                                       dividerID: id, visibleStrip: strip, slot: slot, outside: outside)
                }.value
                // Wait for delayed AX updates before considering another drag.
                for poll in 0..<(result == .sent ? 3 : 1) {
                    try? await Task.sleep(for: .milliseconds(poll == 0 ? 200 : 150))
                    let observed = await Task.detached { ExtrasScanner.scan(owners) }.value
                    guard let current = observed.first(where: { $0.id == live.id && $0.owner == live.owner }),
                          let edge = boundary(), edge.safeToFold, Access.granted else {
                        result = .missing
                        continue
                    }
                    guard MoveCheck.confirmed(current, hidden: hidden, slot: slot, observed: observed, edge: edge)
                    else { continue }
                    if let i = items.firstIndex(where: { $0.id == live.id }) { items[i] = current }
                    layout.measure([current], at: edge)
                    if hidden { layout.move(item.id, to: index ?? max(0, row.count - 1), among: items) }
                    save()
                    return
                }
                if result == .deliveryFailed || result == .unavailable { break }
            }
            if wasHidden { restoreOnClose = false }
            warning = "\(item.title) — \(result.message)"
        }
    }
}
