import AppKit
import BarCore
import Combine
import OSLog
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

let moveLog = Logger(subsystem: "ph.devlin.MenubarExtension", category: "Movement")

@MainActor
final class BarController: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    private static let storageKey = "layout-v1"
    private var owners: @MainActor () -> [Owner] = ExtrasScanner.owners
    private var toggle: NSStatusItem!
    private var spacer: NSStatusItem?
    private var editor: NSWindow?
    private var trayPanel: TrayPanel?
    private var repositioned = false
    private var checkControlsOnLaunch = false
    private var deferred: DispatchWorkItem?
    private var scanAgain = false
    private var generation = 0
    private var iconCache: [Owner: NSImage] = [:]
    private var captureTask: Task<Void, Never>?
    @Published private var artwork = MenuBarArtwork()
    @Published private(set) var useMenuBarIcons = UserDefaults.standard.bool(forKey: "useMenuBarIcons")
    @Published private(set) var needsRecordingAccess = false
    private var acting = false
    private var spacerCheck: Task<Void, Never>?
    private var transition: Task<Void, Never>?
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

    var row: [Extra] {
        layout.folded ? layout.row(from: items) : items.filter { layout.inRow($0.id) }
    }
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
    // The opt-in live test owns its status items in the XCTest process.
    func fixtureEditor(owner: Owner, spacer: NSStatusItem, arrow: NSStatusItem) -> NSWindow {
        owners = { [owner] }
        self.spacer = spacer
        toggle = arrow
        useMenuBarIcons = false
        let window = makeEditorWindow()
        editor = window
        return window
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
        shortcuts.start { [weak self] in self?.toggleTrayFromKeyboard() }
        startUpdates()
        if !trusted || saved == nil {
            if !loginLaunch { arrange() }
        } else {
            rescanSoon()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        arrange()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        deferred?.cancel()
        transition?.cancel()
        spacerCheck?.cancel()
        captureTask?.cancel()
        shortcuts.stop()
        spacer?.length = 1
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    private func installItems(reset: Bool = false) {
        let offset = NSScreen.main.map { MenuBarRegion($0).dividerOffset } ?? 300
        MenuBarControls.prepare(.standard, dividerOffset: offset, reset: reset)
        toggle = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        toggle.autosaveName = MenuBarControls.chevron
        toggle.isVisible = true
        if let button = toggle.button {
            button.toolTip = "Menubar Extension · Right-click for settings"
            button.target = self
            button.action = #selector(statusClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateArrow(open: false)
        // Create together. Inserting a spacer later can split the pair on a busy bar.
        let blank = NSStatusBar.system.statusItem(withLength: 1)
        blank.autosaveName = MenuBarControls.spacer
        blank.isVisible = true
        blank.button?.isEnabled = false
        blank.button?.setAccessibilityElement(false)
        spacer = blank
    }

    func restoreControls() {
        guard !moving else { return }
        closeTray()
        repositioned = true
        checkControlsOnLaunch = false
        showOriginals()
        layout.folded = false
        save()
        if let spacer { NSStatusBar.system.removeStatusItem(spacer) }
        NSStatusBar.system.removeStatusItem(toggle)
        installItems(reset: true)
        warning = "Icons left of the chevron will be hidden. Review both groups before clicking Done."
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
        spacerCheck?.cancel()
        spacerCheck = nil
        captureTask?.cancel()
        generation += 1
        folding = false
        spacer?.length = 1
        correctlyPlaced = false
        folded = false
    }

    private func boundary() -> Boundary? {
        guard let frame = toggle.button?.window?.frame, let primary = NSScreen.screens.first,
              MenuBarRegion.region(for: toggle) != nil else { return nil }
        return MenuBarRegion.boundary(chevron: frame, top: primary.frame.maxY)
    }

    @objc func hideLeftSide() {
        guard !folded, trusted, !folding, !moving else { return }
        warning = nil
        // This is a user preference. WindowServer observations are temporary.
        layout.folded = true
        save()
        folding = true
        refresh()
    }

    func done() {
        guard !moving else { return }
        editor?.close()
        if pane == .layout && correctlyPlaced { hideLeftSide() }
    }

    @objc func keepVisible() {
        guard !moving else { return }
        showOriginals()
        layout.folded = false
        save()
        editor?.close()
        closeTray()
        rescanSoon()
    }

    @objc private func statusClick() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            closeTray()
            showMenu()
        } else { toggleTray() }
    }

    func closeTray() {
        guard let panel = trayPanel else { return }
        trayPanel = nil
        panel.close()
        updateArrow(open: false)
        if editor == nil && !folding { captureTask?.cancel() }
    }

    @objc func toggleTray() {
        if trayPanel != nil { closeTray() }
        else { showTray() }
    }

    private func toggleTrayFromKeyboard() {
        if trayPanel != nil { closeTray() }
        else { showTray(keyboard: true) }
    }

    func showTray(keyboard: Bool = false) {
        guard !moving, !acting, trayPanel == nil else { return }
        guard Access.granted else {
            refresh()
            arrange()
            return
        }
        let anchor = MenuBarRegion.region(for: toggle) == nil ? nil : toggle.button?.window
        guard let screen = anchor?.screen ?? editor?.screen ?? NSScreen.main else { return }
        let panel = TrayPanel(bar: self, screen: screen, anchor: anchor?.frame)
        trayPanel = panel
        panel.present(keyboard: keyboard)
        updateArrow(open: true)
        refresh()
    }

    private func showMenu() {
        guard let button = toggle.button else { return }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "") {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        add("Show Extension", #selector(toggleTray))
        add("Menu Bar Layout…", #selector(arrange))
        if layout.folded { add("Reveal Originals", #selector(keepVisible)) }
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
        if name == .layout { rescanSoon() }
        else if !folding { captureTask?.cancel() }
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
        if pane == .layout || !trusted || trusted != Access.granted { refresh() }
    }
    func windowDidResignKey(_ notification: Notification) { shortcuts.cancel() }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === editor else { return }
        shortcuts.cancel()
        editor = nil
        if !folding { captureTask?.cancel() }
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
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(controlMoved), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(becameActive), name: NSApplication.didBecomeActiveNotification, object: nil
        )
    }

    @objc private func becameActive(_ notification: Notification) {
        if useMenuBarIcons || !trusted || trusted != Access.granted { refresh() }
    }

    @objc private func controlMoved(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === toggle.button?.window || window === spacer?.button?.window else { return }
        guard !moving, !folding, transition == nil else { return }
        rescanSoon()
    }

    @objc private func systemChanged(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.didWakeNotification:
            shortcuts.activate()
            screenChanged()
        case NSWorkspace.activeSpaceDidChangeNotification:
            screenChanged()
        default:
            rescanSoon(delay: 1.1)
        }
    }

    @objc private func displayChanged(_ notification: Notification) {
        screenChanged()
    }

    // A Space transition invalidates both the panel anchor and any scan or
    // screenshot still in flight. Leave the spacer and saved layout alone.
    func screenChanged() {
        closeTray()
        deferred?.cancel()
        captureTask?.cancel()
        spacerCheck?.cancel()
        spacerCheck = nil
        generation += 1
        transition?.cancel()
        transition = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            transition = nil
            if layout.folded && !moving { restoreSpacer() }
            refresh()
        }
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

    func reconcileAccess(_ allowed: Bool) {
        if trusted != allowed { trusted = allowed }
        if allowed {
            // A replacement build may receive Accessibility only after launch.
            if layout.folded && !folded && !folding && !moving {
                moveLog.notice("Restoring saved hidden group")
                folding = true
            }
            return
        }
        closeTray()
        if folded || folding { showOriginals() }
        if !items.isEmpty { items = [] }
        iconCache.removeAll()
        captureTask?.cancel()
        artwork = MenuBarArtwork()
    }

    func refresh() {
        reconcileAccess(Access.granted)
        guard trusted, !moving, transition == nil, spacerCheck == nil else { return }
        if folded, case .expand = spacerPlacement {
            // Repair a collapsed spacer before waiting on any remote app.
            restoreSpacer()
            return
        }
        guard !scanning else {
            scanAgain = true
            return
        }
        scanning = true
        let epoch = generation
        let apps = owners()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let batch = ExtrasScanner.scan(apps)
            DispatchQueue.main.async { self?.receive(batch, epoch: epoch) }
        }
    }

    private func receive(_ batch: [Extra], epoch: Int) {
        scanning = false
        let repeatScan = scanAgain
        scanAgain = false
        guard !moving, transition == nil, spacerCheck == nil else { return }
        guard Access.granted, generation == epoch else { refresh(); return }
        let running = owners()
        let updated = layout.reconcile(batch, previous: items, running: running)
        if updated != items { items = updated }
        let live = Set(items.map(\.owner))
        iconCache = iconCache.filter { live.contains($0.key) }
        if folded {
            // Keep artwork and availability current even when auto-hide or a Space
            // transition makes the menu bar unsuitable for measuring positions.
            guard spacerPlacement == .hidden else {
                refreshArtwork()
                restoreSpacer()
                return
            }
            if !correctlyPlaced { correctlyPlaced = true }
        }
        let edge = boundary()
        if folded, !acting, let edge {
            // Only a confirmed visible window can remove an item from the hidden row.
            let windows = StatusWindow.visible()
            let measured = items.filter { item in
                guard let center = item.center, let primary = NSScreen.screens.first else { return false }
                let point = CGPoint(x: center.x, y: primary.frame.maxY - center.y)
                return StatusWindow.match(item, in: windows) != nil ||
                    (edge.isLeft(center) == true && !NSScreen.screens.contains { $0.frame.contains(point) })
            }
            var candidate = layout
            candidate.measure(measured, at: edge)
            if candidate != layout { layout = candidate; save() }
        }
        if !folded {
            let ready = edge?.safeToFold == true && aligned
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
                candidate.rememberPositions(items, at: edge)
                if candidate != layout {
                    layout = candidate
                    save()
                }
            }
        }
        // Optional artwork must never delay hiding or leave the group exposed.
        if folding { restoreSpacer() }
        if repeatScan { refresh(); return }
        refreshArtwork()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(layout) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    func forget(_ item: Extra) {
        guard !item.available else { return }
        items.removeAll { $0.id == item.id }
        layout.forget(item.id)
        save()
    }

    func openRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func setMenuBarIcons(_ enabled: Bool) {
        useMenuBarIcons = enabled
        UserDefaults.standard.set(enabled, forKey: "useMenuBarIcons")
        if enabled && !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        refreshArtwork()
    }

    private func refreshArtwork() {
        captureTask?.cancel()
        captureTask = nil
        needsRecordingAccess = useMenuBarIcons && !CGPreflightScreenCaptureAccess()
        guard useMenuBarIcons, !needsRecordingAccess, Access.granted else {
            artwork = MenuBarArtwork()
            return
        }
        guard transition == nil else { return }
        artwork.retain(items)
        let arranging = pane == .layout && editor?.isVisible == true
        guard folding || arranging || trayPanel?.isVisible == true else { return }
        let targets = arranging && !folding ? items : row
        // A refresh can interrupt a batch. Keep each validated icon as it arrives.
        captureTask = Task { [weak self] in
            await MenuBarArtwork.update(targets) { image, item in
                self?.artwork.store(image, for: item) ?? false
            }
        }
    }

    func image(for item: Extra) -> NSImage? {
        if let image = artwork.image(for: item) { return image }
        if let identifier = item.statusIdentifier, let symbol = Artwork.systemFallback(identifier) {
            return symbol
        }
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
        guard !acting, !moving, transition == nil else { return }
        closeTray()
        guard Access.granted, layout.inRow(item.id), owners().contains(item.owner) else {
            arrange()
            warning = "This item changed. Refresh and try again."
            return
        }
        acting = true
        warning = nil
        let epoch = generation
        // The dropdown is independent of the spacer. Address just this extra,
        // even when the owner keeps a menu or unrelated panel open.
        Task { @MainActor in
            guard epoch == generation, Access.granted, owners().contains(item.owner) else {
                acting = false
                refresh()
                return
            }
            let result = await Task.detached {
                ExtrasScanner.open(item, contextMenu: contextMenu)
            }.value
            acting = false
            guard epoch == generation else { return }
            complete(result, for: item)
        }
    }

    private var aligned: Bool {
        guard let blank = spacer?.button?.window, let arrow = toggle.button?.window else { return false }
        return MenuBarRegion.adjacent(spacer: blank.frame, chevron: arrow.frame)
    }

    private var spacerPlacement: SpacerPlacement {
        SpacerPlacement(ready: boundary()?.safeToFold == true && aligned,
                        length: spacer?.length ?? 0,
                        actualWidth: spacer?.button?.window?.frame.width ?? 0,
                        displayWidth: NSScreen.screens.map { $0.frame.width }.max() ?? 0)
    }

    private func restoreSpacer() {
        guard layout.folded, trusted, !moving, transition == nil, spacerCheck == nil else { return }
        if spacerPlacement == .hidden {
            folding = false
            folded = true
            correctlyPlaced = true
            return
        }
        folding = true
        spacerCheck = Task { @MainActor [weak self] in
            guard let self else { return }
            let confirmed = try? await SpacerPlacement.restore {
                Access.granted ? self.spacerPlacement : .unsettled
            } expand: { width in
                self.spacer?.length = width
                self.folded = true
            }
            guard !Task.isCancelled else { return }
            spacerCheck = nil
            folding = false
            guard Access.granted else { reconcileAccess(false); return }
            correctlyPlaced = confirmed == true
            guard confirmed == true else {
                moveLog.notice("Waiting for stable menu bar controls")
                return
            }
            folded = true
            generation += 1
            moveLog.notice("Hidden group confirmed")
            refresh()
        }
    }

    func watchMenuBar() async {
        guard editor != nil else { return }
        var previous = StatusWindow.visible()
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
            guard editor?.isVisible == true, pane == .layout, !moving, !acting,
                  !folding, !scanning, ExtrasScanner.inputSettled else { continue }
            let current = StatusWindow.visible()
            if current != previous {
                previous = current
                refresh()
            }
        }
    }

    private func complete(_ result: ExtrasScanner.Outcome, for item: Extra) {
        switch result {
        case .opened: break
        case .uncertain:
            warning = "No confirmation from \(item.owner.name)."
        case .unsupported, .missing:
            arrange()
            let recovery = layout.folded
                ? "Right-click the arrow and choose Reveal Originals."
                : "Try the original icon in the menu bar."
            warning = "\(item.owner.name) didn’t respond. \(recovery)"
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
    /// Resolve both rows against the real menu bar before committing a drop.
    func transfer(_ item: Extra, hidden: Bool, index: Int? = nil) {
        guard pane == .layout, editor?.isVisible == true, !moving else { return }
        guard !folding, !acting, transition == nil, trusted else {
            warning = trusted ? "Wait for the menu bar to settle, then try again." : "Check Accessibility access."
            return
        }
        guard let live = items.first(where: { $0.id == item.id && $0.owner == item.owner }) else {
            warning = MoveResult.missing.message
            refresh()
            return
        }
        moveLog.notice("Move requested hidden=\(hidden) index=\(index ?? -1)")
        let wasHidden = layout.inRow(item.id)
        let entries = hidden ? row : otherItems
        if wasHidden == hidden {
            guard let index, entries.indices.contains(index), entries[index].id != item.id else { return }
        }
        warning = nil
        guard live.available else {
            warning = "\(item.title) is unavailable. Refresh to check again."
            refresh()
            return
        }
        let slot = index.map { VisibleSlot(in: entries, excluding: item.id, index: $0) }
        // An existing background scan may still describe the old placement.
        let refold = folded
        if refold { showOriginals() }
        generation += 1
        let epoch = generation
        moving = true
        Task { @MainActor in
            defer {
                moving = false
                if refold && Access.granted { folding = true }
                refresh()
            }
            if refold { try? await Task.sleep(for: .milliseconds(220)) }
            let affectedOwners = Array(Set([live.owner] + (slot?.neighbours.map(\.owner) ?? [])))
            var result = MoveResult.busy
            var attempts = MoveCheck()
            while attempts.beginAttempt() {
                for _ in 0..<10 where !ExtrasScanner.inputSettled {
                    try? await Task.sleep(for: .milliseconds(40))
                }
                guard epoch == generation, pane == .layout, editor?.isKeyWindow == true, ExtrasScanner.inputSettled else {
                    moveLog.error("Editor lost focus or input still active")
                    warning = MoveResult.busy.message
                    return
                }
                guard Access.granted else {
                    moveLog.error("Accessibility unavailable")
                    warning = "Allow Accessibility for this copy of Menubar Extension."
                    return
                }
                guard owners().contains(live.owner) else {
                    moveLog.error("Icon owner changed")
                    warning = MoveResult.missing.message
                    return
                }
                let area = MenuBarRegion.region(for: toggle)
                guard aligned, let area, let edge = boundary(), edge.safeToFold,
                      let frame = toggle.button?.window, let screen = NSScreen.screens.first else {
                    moveLog.error("Chevron unavailable")
                    warning = "The chevron is out of reach. Click Restore Controls."
                    return
                }
                let target = hidden ? (spacer?.button?.window ?? frame) : frame
                let endX = hidden ? target.frame.minX : target.frame.maxX
                let id = Int64(target.windowNumber)
                let strip = CGRect(x: area.strip.minX, y: screen.frame.maxY - area.strip.maxY,
                                   width: area.strip.width, height: area.strip.height)
                let delivery = await Task.detached {
                    ExtrasScanner.move(live, hidden: hidden, at: edge, destinationX: endX,
                                       dividerID: id, visibleStrip: strip, slot: slot)
                }.value
                moveLog.notice("Move result=\(String(describing: delivery), privacy: .public)")
                result = delivery
                // Wait for delayed AX updates before considering another drag.
                for poll in 0..<(result == .sent ? 3 : 1) {
                    try? await Task.sleep(for: .milliseconds(poll == 0 ? 200 : 150))
                    let observed = await Task.detached { ExtrasScanner.scan(affectedOwners) }.value
                    guard epoch == generation else { return }
                    guard let current = observed.first(where: { $0.id == live.id && $0.owner == live.owner }),
                          let edge = boundary(), edge.safeToFold, Access.granted else {
                        result = .missing
                        continue
                    }
                    guard MoveCheck.confirmed(current, hidden: hidden, slot: slot, observed: observed, edge: edge)
                    else { continue }
                    if let i = items.firstIndex(where: { $0.id == live.id }) { items[i] = current }
                    moveLog.notice("Position confirmed")
                    layout.measure([current], at: edge)
                    save()
                    return
                }
                if delivery == .deliveryFailed || delivery == .unavailable || delivery == .offscreen { break }
            }
            moveLog.error("Position not confirmed")
            warning = "\(item.title) — \(result.message)"
        }
    }
}
