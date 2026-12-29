import AppKit
import BarCore
import ScreenCaptureKit

@MainActor
struct MenuBarArtwork {
    private var icons: [String: (pid: pid_t, image: NSImage)] = [:]

    func image(for item: Extra) -> NSImage? {
        guard let icon = icons[item.id], icon.pid == item.owner.pid else { return nil }
        return icon.image
    }

    mutating func retain(_ items: [Extra]) {
        let live = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.owner.pid) })
        icons = icons.filter { live[$0.key] == $0.value.pid }
    }

    mutating func store(_ image: NSImage, for item: Extra) -> Bool {
        guard let mode = Artwork.rendering(for: image, capture: true) else { return false }
        image.isTemplate = mode == .template
        icons[item.id] = (item.owner.pid, image)
        return true
    }

    static func update(_ items: [Extra], accept: (NSImage, Extra) -> Bool) async {
        var pending = items.filter { $0.available && $0.center != nil }
        for attempt in 0...1 {
            guard !pending.isEmpty, !Task.isCancelled else { return }
            if attempt == 1 { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled, Access.granted, CGPreflightScreenCaptureAccess(),
                  let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            else { continue }
            let windows = StatusWindow.visible(includeOffscreen: true)
            let batch = pending
            pending.removeAll()
            for item in batch {
                guard !Task.isCancelled else { return }
                guard let target = StatusWindow.match(item, in: windows),
                      let window = content.windows.first(where: {
                          Int64($0.windowID) == target.id && $0.owningApplication?.processID == target.pid &&
                              $0.frame == target.rect
                      }), let image = await capture(window), !Task.isCancelled,
                      Access.granted, CGPreflightScreenCaptureAccess(), accept(image, item) else {
                    pending.append(item)
                    continue
                }
            }
        }
    }

    private static func capture(_ window: SCWindow) async -> NSImage? {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int(ceil(window.frame.width * scale))
        config.height = Int(ceil(window.frame.height * scale))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.backgroundColor = NSColor.clear.cgColor
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        else { return nil }
        return NSImage(cgImage: image, size: window.frame.size)
    }
}
