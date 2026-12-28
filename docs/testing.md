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

The test takes focus, creates disposable status items and uses real mouse events. It checks that dragging between editor rows moves the original across the chevron in both directions, then checks left and right clicks through the dropdown. A skipped test gives no coverage. Test folding and third-party menus separately using [the release checklist](../RELEASING.md).
