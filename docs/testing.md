# Behavioral verification

Use XCTest in `Tests/MenubarExtensionTests`. Choose a focused suite for the contract. LayoutTests exercises persistence and reconciliation, PlacementTests geometry and movement, EditorTests drop handling and sizing, ArtworkTests rendering and LoginItemTests service transitions. For setup-script behavior use `bash scripts/test-setup.sh` with its disposable identity and mock CLI. Never use production credentials for tests.

Exercise the narrowest real production boundary through public behavior or the actual module. Check outcomes, failures, side effects and persisted state. Use focused integration checks across components. Cover reported regressions, meaningful boundaries and plausible security or data-loss failures. Avoid redundant permutations. Preserve existing assertions unless behavior intentionally changes. Add only a minimal seam when justified. If automation is impractical, keep regression coverage and report the strongest feasible check and its limits.

Do not duplicate decisions in tests or substitute source matching, private helper details, snapshots or statement order for behavior. Assert minimal text only when it is the contract, such as serialized output, generated artifacts, CLI messages, configuration or required instructions.

For visual regression only, read [UI guidance](ui.md) before comparing. Render sample windows from the repository root with an existing output directory.

```sh
mkdir -p .build/preview
MENUBAR_PREVIEW_DIR="$PWD/.build/preview" swift test --filter EditorTests/testEditorResizesAndRetainsBothGroups
```

The preview uses sample items. It cannot prove system permission behavior, movement of real menu extras or login launch.

## Live menu bar regression

On an unlocked Mac with Accessibility granted to the test host, run this separately from other UI automation. Leave the pointer and keyboard alone during the test.

```sh
MENUBAR_LIVE_TEST=1 swift test --filter LiveMenuBarTests
```

The test takes focus, creates disposable status items and uses real mouse events. It checks that dragging between editor rows moves the original across the chevron in both directions, then checks left and right clicks through the dropdown. It briefly hides items left of the test spacer, invokes the Space change handler and shrinks the spacer to check recovery. It does not switch desktops. A skipped test gives no coverage.

## Hidden icons and Spaces

Quit other organizers and any installed copy before running the local build. The build shares the installed app's settings and may need its own Accessibility approval. Keep the installed app in place.

1. In Menu Bar Layout, place at least two icons in Hidden. Note their order and click Done. Check that the originals disappear. Open the tray and editor separately. Both should show the same icons in order.
2. Switch rapidly between two desktops with the tray open, then with it closed. Include a full-screen app. The old tray should close, stay closed and leave the group hidden. Reopen the tray on each desktop. Check for missing or blank icons.
3. Click one hidden icon. Leave its menu open, dismiss it and try a right-click. The rest of the group should stay hidden throughout. Record the app name and click type for any menu that requires Reveal Originals.
4. Repeat with Use menu bar icons off, then with it on if Screen Recording is already allowed. Check that each slot retains recognizable artwork or a fallback even when an item becomes temporarily unavailable.
5. Sleep and wake, change displays if available, then quit and relaunch. Check hidden state and order. Select Reveal Originals, switch desktops and verify that the group stays visible until Hide Left Side. Check that canceling or failing an editor move restores the previous hidden state.

For release checks also see [the release checklist](../RELEASING.md).
