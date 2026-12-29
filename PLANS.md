# Menubar Extension

Keep extra Mac menu bar items accessible behind one arrow. Prioritize moving, finding and opening existing items with a simple two-row editor.

## Shared decisions

- macOS owns original icons and their positions. Both rows and the dropdown follow observed placement. An unavailable item and a removed app have different lifetimes.
- Opening the editor preserves the current hidden group. The chevron marks the boundary. Done hides the group on its left when safe. An editor move can temporarily reveal originals. Opening the tray or acting on a single item keeps the group hidden. A Space, display or wake event closes the old tray and preserves the user's choice. Preserve recovery through reopening the app and revealing originals.
- Accessibility supports discovery, movement and menu actions. Optional artwork permissions must never gate basic management. Keep settings and layout local.
- Support macOS 14+, Apple silicon and Intel. Preserve the existing bundle identity and signed update path across upgrades.

## Feature status

- **Layout and tray** — v1.0.2 shipped horizontal rows, resizing, scroll indicators and drag ordering. Global Option-drag and Show Names were removed. v1.0.3 replaces automatic shortcuts with verified moves and adds optional per-item artwork. v1.0.4 uses native drag sessions and a horizontal dropdown. Spacer recovery and blank capture rejection are under test. Live tests use disposable status items. [Mac verification](docs/testing.md#hidden-icons-and-spaces) remains pending for Space switches, third-party menus, permission transitions, display changes and relaunch.
- **Controls and preferences** — the arrow and configurable Control + Option + M toggle the tray. Login launch is menu-bar only. Read [setup and recovery](README.md#set-up-your-menu-bar) before changing these interactions or their dependencies.
- **Distribution** — v1.0.2 shipped with signed Sparkle updates. Verify detection from the preceding published version on each release. Consult the release route only for release work.

Update this index for durable decisions, priorities, feature status and major verified milestones. Record substantial requirements or deferrals in the owning feature plan and link it here when needed. Keep temporary handoffs, command output and per-change history out. Mark completion only after verification and reopen items if manual checks fail.
