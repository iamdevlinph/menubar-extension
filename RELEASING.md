# Releasing Menubar Extension

These steps apply to a future public release. The interactive product preview is independent of releases.

## One-time configuration

- Use a protected GitHub Actions environment named `macos-release` with deployment restricted to `main`. Configure the five Apple environment secrets used by the other Mac apps. They are `APPLE_CERTIFICATE_BASE64` (a base64-encoded Developer ID Application identity exported as a .p12), `APPLE_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`, `APPLE_ID` and `APPLE_APP_SPECIFIC_PASSWORD`.
- On the maintainer’s Mac, sign in to GitHub CLI with access to manage this repository’s environment. Run `bash scripts/setup-sparkle.sh` from this repository. It uses the app-specific Keychain account `ph.devlin.MenubarExtension`, sets the environment variable `SPARKLE_PUBLIC_KEY` and uploads the environment secret `SPARKLE_PRIVATE_KEY`. Back up the signing key securely. Existing installations depend on the original signing key.
- Keep certificates, key material, passwords and local configuration out of commits, issues and logs.

## Preflight on a Mac

1. Run `swift test` and `bash scripts/package.sh`. Copy the app from the resulting disk image to Applications.
2. Confirm onboarding, denial and approval of Accessibility. Check that neither missing permission nor quitting leaves original items hidden.
3. With several third-party menu bar apps open, move a test item in each direction. Check Command-drag fallback and recovery through **Reveal Originals**. Try a full menu bar, an external display and a display with a notch.
4. Open and dismiss the tray with the arrow and shortcut. Drag across rows, enable names, restart one of the apps and relaunch Menubar Extension. Verify that the order survives and that each tile invokes the intended menu. Test a conflicting shortcut, cancellation and reset.
5. Switch on **Start at login** in Settings. Approve in Login Items if prompted. Sign out and back in. Confirm the app starts without a settings window. Disable the switch and confirm it no longer starts automatically.

## Publish a version

1. Update `VERSION` with a new three-part version and review `RELEASE_NOTES.md`. Verify the main branch and its macOS checks.
2. After the repository is public and a release is intended, run **Sign and publish Menubar Extension** from Actions on `main`. Enter the exact matching tag, for example `v0.1.0`. The workflow only runs on explicit dispatch. It refuses an existing release tag.
3. The job builds universal packages, signs the app and its nested Sparkle components, notarizes and staples the app and DMG, verifies Gatekeeper, and signs and verifies the ZIP and feed. It compares the uploaded draft assets with the local files before publishing.
4. Verify the public DMG, ZIP and `appcast.xml` and install the DMG on a clean Mac. For later versions, check updating from the previous signed version. If publishing stops at a draft, inspect the draft and the logs before retrying. Keep a published tag immutable.
