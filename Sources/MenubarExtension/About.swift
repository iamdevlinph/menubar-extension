import AppKit
import SwiftUI

enum AboutInfo {
    static let name = "Menubar Extension"
    // Fetching the process icon through IconServices can block the main thread.
    @MainActor static let icon: NSImage = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) { return image }
        return NSImage(systemSymbolName: "chevron.down.square", accessibilityDescription: name)
            ?? NSImage(size: NSSize(width: 88, height: 88))
    }()

    static let website = URL(string: "https://projects.devlin.ph/apps/menubar-extension")!
    static let author = URL(string: "https://github.com/iamdevlinph")!

    static func versionLabel(_ info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        guard let version = info?["CFBundleShortVersionString"] as? String,
              !version.isEmpty else { return "Development build" }
        return "Version \(version)"
    }
}

@MainActor
struct AboutView: View {
    @ObservedObject var updates: UpdateAction

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: AboutInfo.icon)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 88, height: 88).accessibilityHidden(true)
            Text(AboutInfo.name).font(.title.bold())
            Text(AboutInfo.versionLabel()).foregroundStyle(.secondary)
            if updates.isConfigured {
                UpdateButton(action: updates)
            } else {
                Text("Updates are off in this development build.").font(.callout).foregroundStyle(.secondary)
            }
            Link("@iamdevlinph", destination: AboutInfo.author)
            Divider().frame(width: 310)
            Link("Project Website ↗", destination: AboutInfo.website)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
