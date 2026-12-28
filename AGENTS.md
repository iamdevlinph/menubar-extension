# Project-Specific Instructions

Menubar Extension is a native macOS 14+ Swift package. `Sources/BarCore` owns layout identity, ordering and reconciliation. `Sources/MenubarExtension` owns AppKit controls, SwiftUI views, Accessibility, login and Sparkle. Check `Package.swift`, relevant configuration, callers and nearby implementations before editing.

## Select context before planning

Follow the whole applicable instruction chain and stronger local rules. Classify the change and its necessary verification first. Read only matching routes before work, combine them for mixed tasks and reconsider if scope expands. Unrelated tooling needs none.

- Product behavior, priorities or state → [PLANS.md](PLANS.md) for shared decisions and the affected area only. Follow the current request if it changes a decision and update its owner.
- Appearance or interaction → [UI guidance](docs/ui.md). Skip for model-only edits and nonvisual tests.
- Writing tests or designing regression coverage → [test guidance](docs/testing.md). Skip for styling alone. Visual regression work uses both guides.
- User setup, permissions or recovery → relevant sections of [README.md](README.md).
- Packaging → [Build from source](README.md#build-from-source) and `scripts/package.sh`. Only for requested or required release work read [RELEASING.md](RELEASING.md) and the selected release path. For hosted jobs inspect `.github/workflows/release.yml`. For this Mac inspect `release-local.py` if present. Check `VERSION` and `RELEASE_NOTES.md` together for a release.

## Boundaries

- Preserve dirty and untracked work, existing installations and preferences. No destructive Git commands or reversions without explicit approval. Stage, commit, tag, push or publish only with explicit authorization for that operation. Keep published tags and releases immutable.
- Never expose or commit secrets. Keep tracing off around credentials. Preserve Keychain identities and Sparkle key continuity. Never bypass signing, notarization, Gatekeeper or update verification. Ad hoc builds are local only. Do not run credential setup, trigger Actions or publish as a test.
- Respect macOS permissions. Move only the requested item on explicit interaction. Never target an ambiguous window. Icon capture requires opt-in and permission, is limited to individual status windows and stays in memory.
- Keep changes local. No new frameworks, architecture changes or major reorganizations without approval. If blocked, explain the smallest safe change and wait for approval. Leave dependencies, global tools and environment alone unless required. Pin dependency updates exactly. Run database commands only if required.

## Implementation and verification

Reuse existing owners, types and components. Keep shared behavior in one place unless lifecycle or scope differs. Name domain limits and timings, use enums for repeated closed choices and leave obvious structural literals inline. Preserve external names at boundaries, validate inputs, map once and refresh affected caches after changes.

Use approved editing and search tools. Keep controllers focused on orchestration. Separate independently changeable views, system access and testable logic under descriptive feature-local names. Keep inseparable details inline. Match nearby Swift conventions and explain only non-obvious constraints. Review structure, correctness and maintainability after stabilizing features. Get independent review for high-risk changes under the active delegation policy.

Run the narrowest real check for changed behavior, such as `swift test --filter PlacementTests`. Broaden to `swift test` for shared behavior, failures or release requirements. Preserve regression coverage. Report changed files and behavior, commands and results, manual gaps and affected plan status.

After substantial work quietly review avoidable context, delegation, checks and commits. Reuse still-valid evidence without skipping quality or safety gates. Reduce effort only within policy and without loss of quality. Consolidate proven improvements when in scope or propose actionable ones. No routine logs. Report usage only from reliable task data, labeling estimates and their basis. Never guess or run extra measurements for usage.

## Guidance maintenance

Keep this baseline small. Update durable decisions and verification status in their owning plan. Route substantial conditional detail directly by trigger, exclusions and dependencies. Reserve `.agents/skills` for concrete repeatable procedures. Validate skill name and trigger in YAML and specify exactly when each owned reference is needed. Preserve other tools’ routes and global delegation settings.

For template refresh, reconciliation required, sync or mark-applied requests use the global `$codex-kit-reconcile-agents` skill. `TEMPLATE_AGENTS.md` is staged reference only. Preserve local adaptations and bookkeeping. Flag template-level changes with the exact target section and reusable addition or replacement, rationale and prior behavior where relevant. Propose them in `iamdevlinph/codex-kit` for packaging and publication before downstream refresh. Never run project sync on the user’s behalf.
