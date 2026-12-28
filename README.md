# Menubar Extension

<img src="Resources/AppIcon.png" width="96" height="96" align="right" alt="">

Menubar Extension keeps extra Mac menu bar icons in a tray under a single arrow.
Click the arrow or press **Control + Option + M** to open or close it.
Hold **Option** and drag a highlighted icon down from the menu bar to add it to the tray, even when the tray is closed.

**macOS 14 or later** · Apple silicon and Intel · Signed and notarized

[Get the latest release](https://github.com/iamdevlinph/menubar-extension/releases/latest) · [Try the interactive preview](https://projects.devlin.ph/apps/menubar-extension)

Open the `.dmg` from the release assets and drag **Menubar Extension** into Applications. The app can check for signed updates from **About**.

## Set up your menu bar

1. Quit other menu bar organizers before arranging icons. Open Menubar Extension from Applications and allow it under **System Settings → Privacy & Security → Accessibility**.
2. In **Arrange Icons**, click an icon to change groups or drag it between the two areas. **Show Tray** works even when the arrow is out of reach. **Restore Controls** asks macOS to move the arrow and divider closer to the clock. Check the groups after restoring.
3. Click **Done**. Open the tray and drag icons to rearrange them, including across rows. This order is saved independently of the original menu bar order. With a tile focused, **Option + Left/Right** moves it one place.
4. Click a tile to open its menu. Option-click requests the app’s context menu. Right-click a tile for placement, ordering and menu actions.

Right-click the arrow to open **Arrange Icons**, **Settings** or **About**. Settings lets you change, clear or reset the shortcut, show app names, disable Option-drag, and turn on **Start at login**. If macOS requests approval, follow **Allow in Login Items**. Login launch runs in the menu bar.

## Move icons from the menu bar

Hold **Option** until the icons you can move have blue outlines. Drag one down until you see the release prompt. Release the mouse first, then Option. To cancel, return to the menu bar or release Option first. Drag a tray icon back up to the menu bar to restore it.

When macOS does not confirm a move, a blue link badge marks a tray shortcut. The original can still be visible. Right-click the shortcut to retry hiding the original or remove the shortcut. For manual placement, open **Arrange Icons** and hold **Command** while dragging the original horizontally in the menu bar. Icons to the left of the bold divider go in the tray when you click **Done**. Keep the arrow on the right of the divider.

## Compatibility and recovery

The tray represents other apps with their application artwork. A missing or transparent image falls back to an initial. A warning badge marks an item that temporarily stopped responding. Hover to see its name. Quit apps disappear until they launch again.

macOS owns the original icons. Menubar Extension expands a spacer to push the group to its left out of view. A few system items are fixed. Some utilities do not expose accessible items or menu actions, and their menus may need the original icon to be visible. A notch, multiple displays and menu bar auto-hide can affect placement. The web demo simulates these moves with sample icons.

- Right-click the arrow and choose **Reveal Originals** to see all items again. **Refresh Icons** rescans running apps.
- If the arrow is out of reach, reopen Menubar Extension from Applications to open **Arrange Icons**. Use **Restore Controls** or open the tray directly with **Control + Option + M**.
- Quitting removes the spacer. To uninstall, turn off **Start at login**, quit the app, move it to the Trash and remove its Accessibility permission. To also remove saved settings, run `defaults delete ph.devlin.MenubarExtension` after quitting.

## Privacy

Accessibility lets the app locate menu bar items, invoke their menu actions and attempt a Command-drag only when you request a move. Window bounds and process IDs help verify the target. Option-drag observes changes to modifier keys and temporarily highlights eligible menu icons. No Screen Recording permission is required. The app stores layout identifiers, order and preferences locally. It does not save menu titles, take screenshots, monitor typed text or collect analytics. The shortcut recorder listens locally only while recording. Signed releases can check GitHub for updates via Sparkle.

## Build from source

Use a Mac with Xcode and its command line tools. From the repository root, run

```sh
swift test
bash scripts/package.sh
open "dist/MenubarExtension-$(cat VERSION).dmg"
```

Drag **Menubar Extension.app** into Applications and launch it from there.
The package command builds both architectures and checks the app, ZIP, DMG and a simulated installation. Local builds use an ad hoc signature and have updates disabled by default. They are intended for local testing. Rebuilding may require renewing Accessibility permission.

The [release guide](RELEASING.md) covers Developer ID signing, notarization and signed updates. A regular push does not publish an installer.

## License and credits

[GNU General Public License v3.0 only](LICENSE) (`GPL-3.0-only`). The shortcut, login, update and packaging code adapts parts of [QuickSwitch](https://github.com/iamdevlinph/macos-app-switch) and [Snip Snap Send](https://github.com/iamdevlinph/snip-snap-send) by the same author. The app includes Sparkle under its own license, bundled in the app’s Resources folder.
