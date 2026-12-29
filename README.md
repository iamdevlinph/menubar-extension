# Menubar Extension

<img src="Resources/AppIcon.png" width="96" height="96" align="right" alt="">

Menubar Extension keeps extra Mac menu bar icons in a compact horizontal dropdown under one arrow.
Click the arrow or press **Control + Option + M** to open or close it.
Open **Menu Bar Layout** to arrange icons in two horizontal rows.

**macOS 14 or later** · Apple silicon and Intel · Signed and notarized

[Get the latest release](https://github.com/iamdevlinph/menubar-extension/releases/latest) · [Try the interactive preview](https://projects.devlin.ph/apps/menubar-extension)

Open the `.dmg` from the release assets and drag **Menubar Extension** into Applications. The app can check for signed updates from **About**.

## Set up your menu bar

1. Quit other menu bar organizers before arranging icons. Open Menubar Extension from Applications and allow it under **System Settings → Privacy & Security → Accessibility**.
2. Open **Menu Bar Layout**. The editor follows menu bar changes without revealing the hidden group. Drag an icon between **Visible** and **Hidden**. Drag left or right to reorder. Widen the window or scroll either row horizontally to see more items. Drop outside both rows to cancel.
3. Hover to identify an item. Right-click an icon for move actions. When an icon has keyboard focus, Return switches rows and **Option + Left/Right** moves it one place.
4. Click **Done** to hide the icons left of the chevron. Open the tray with the arrow or shortcut. Click or right-click an icon to request its menu while the group stays hidden. Originals may briefly reappear during an editor move. To edit again, choose **Menu Bar Layout** from the arrow’s right-click menu or reopen the app from Applications.

Select the **Settings** tab to change, clear or reset the shortcut and turn on **Start at login**. If macOS requests approval, follow **Allow in Login Items**. Login launch runs in the menu bar.

Moves are checked against the positions reported by macOS. If a move fails, the editor explains what happened. To arrange originals manually, choose **Reveal Originals** from the chevron menu, then Command-drag the icons and choose **Hide Left Side**. Both rows and the dropdown follow the order in the menu bar. Only items on the hidden side belong in the tray.

## Compatibility and recovery

Switching Spaces, waking the Mac or changing displays closes the old dropdown. Reopen it with the arrow or shortcut. The app remembers whether you chose to hide or reveal the originals while macOS repositions the controls. If a previous build already saved the group as visible, check the two rows and click **Done** once.

To show the actual menu bar artwork, enable **Use menu bar icons** in Menu Bar Layout and allow Screen Recording. When a capture fails or returns a blank image, the app keeps its last good image for that running item or uses a system symbol, application artwork or an initial. A warning badge marks an item that temporarily stopped responding. Hover to see its name. Quit apps disappear until they launch again.

macOS owns the original icons. Menubar Extension expands a spacer to push the group to its left out of view. A few system items are fixed. Some utilities do not expose accessible items or menu actions, and their menus may need the original icon to be visible. A notch, multiple displays and menu bar auto-hide can affect placement. The web demo simulates these moves with sample icons.

- If a utility needs its original icon on screen, right-click the arrow and choose **Reveal Originals**. Choose **Hide Left Side** when finished. **Refresh Icons** rescans running apps.
- If the arrow is out of reach, reopen Menubar Extension from Applications to open **Menu Bar Layout**. Choose **More → Restore Controls** to move the chevron closer to the clock. Check the groups after restoring. You can also use **Show Tray** or open the tray directly with **Control + Option + M**.
- Quitting removes the spacer. To uninstall, turn off **Start at login**, quit the app, move it to the Trash and remove its Accessibility permission. To also remove saved settings, run `defaults delete ph.devlin.MenubarExtension` after quitting.

If moving fails, check that the chevron is on screen. **Restore Controls** resets its position and can change which items are hidden. Review the rows before clicking Done. To inspect recent drag and verification events locally, run

```sh
log show --last 5m --predicate 'subsystem == "ph.devlin.MenubarExtension" AND category == "Movement"'
```

## Privacy

Accessibility lets the app find menu bar items, open their menus and move them on request. An editor move sends a short Command-drag to the original icon. Let the move finish before using the pointer again. The shortcut recorder listens locally only while recording. Optional Screen Recording access is used to capture individual status windows for the layout and tray. These images stay in memory and may include text displayed by an icon. Turning the option off clears them. Layout identifiers, order and preferences are saved locally. The app does not collect analytics. Signed releases can check GitHub for updates via Sparkle.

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

[GNU General Public License v3.0 only](LICENSE) (`GPL-3.0-only`). The shortcut, login, update and packaging code adapts parts of [QuickSwitch](https://github.com/iamdevlinph/macos-app-switch) and [Snip Snap Send](https://github.com/iamdevlinph/snip-snap-send) by the same author. The code that targets specific status windows adapts the Quartz event fields from [Ice’s MenuBarItemManager](https://github.com/jordanbaird/Ice/blob/main/Ice/MenuBar/MenuBarItems/MenuBarItemManager.swift) by Jordan Baird (GPL-3.0). The app includes Sparkle under its own license, bundled in the app’s Resources folder.
