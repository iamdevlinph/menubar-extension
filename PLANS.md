# Menubar Extension

Keep extra Mac menu bar items accessible behind one arrow. Prioritize moving, finding and opening existing items with a simple two-row editor.

## Shared decisions

- macOS owns original icons and their positions. The visible row follows observed placement. The tray preserves its own order across rescans and relaunches. An unavailable item and a removed app have different lifetimes.
- Layout editing reveals originals. Done folds the group left of the divider when safe. Opening the tray is separate from arranging icons. Preserve recovery through reopening the app and revealing originals.
- Accessibility supports discovery, movement and menu actions. Optional artwork permissions must never gate basic management. Keep settings and layout local.
- Support macOS 14+, Apple silicon and Intel. Preserve the existing bundle identity and signed update path across upgrades.

## Feature status

- **Layout and tray** — v1.0.2 shipped horizontal rows, resizing, scroll indicators and drag ordering. Global Option-drag and Show Names were removed. v1.0.3 replaces automatic shortcuts with verified moves and adds optional per-item artwork. Live movement, permission transitions, display changes and relaunch checks remain pending.
- **Controls and preferences** — the arrow and configurable Control + Option + M toggle the tray. Login launch is menu-bar only. Read [setup and recovery](README.md#set-up-your-menu-bar) before changing these interactions or their dependencies.
- **Distribution** — v1.0.2 shipped with signed Sparkle updates. Preserve that update path for v1.0.3 and verify detection from v1.0.2. Consult the release route only for release work.

Update this index for durable decisions, priorities, feature status and major verified milestones. Record substantial requirements or deferrals in the owning feature plan and link it here when needed. Keep temporary handoffs, command output and per-change history out. Mark completion only after verification and reopen items if manual checks fail.
