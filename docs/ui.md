# Native interface changes

Before editing, compare the closest shipped surface in `Sources/MenubarExtension`. Use LayoutView for panes and native controls, LayoutRows for drag targets and keyboard moves, RowView for shared icon rendering and tray actions, and ScrollFade for overflow. Match spacing, type, resizing, focus, interaction and disabled or unavailable states. Ask before diverging, resolving conflicting examples or proceeding without a trustworthy analogue. Explain the evidence and affected pattern.

Use native semantics, meaningful labels, help and accessible actions. Keep errors and state understandable without color. Preserve contrast, visible focus, logical keyboard order and VoiceOver equivalents for pointer actions.

Compare the rendered result at relevant widths, appearances and states. Check keyboard navigation, focus and VoiceOver when practical. For a visual regression also read [test guidance](testing.md) before testing. Report unavailable checks.
