# Releasing Menubar Extension

The interactive product preview is independent of GitHub releases.

## One-time configuration

1. On the maintainer’s Mac, sign in to GitHub CLI with `gh auth login --hostname github.com` as the repository owner. Use a clean checkout of the reviewed main branch.
2. Have your Developer ID Application identity exported as a password-protected .p12 file, its export password and your Apple Account email ready. At [account.apple.com](https://account.apple.com/), go to **Sign-In and Security → App-Specific Passwords** and generate a password for Menubar Extension. Keep your regular account password out of this process.
3. Run `bash scripts/setup-release.sh`. Select the .p12 in the file picker. Type the export password, email and Apple app-specific password at the hidden prompts. The script checks the export and detects the Team ID. On first use, approve the local Keychain prompt for Sparkle if asked.
4. The helper creates the `macos-release` environment if missing, limits deployments to `main` and checks that existing rules allow only that branch. It uploads five Apple environment secrets via GitHub CLI. They are `APPLE_CERTIFICATE_BASE64`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`, `APPLE_ID` and `APPLE_APP_SPECIFIC_PASSWORD`. To replace a partial or outdated Apple configuration, use `bash scripts/setup-release.sh --replace-apple`.
5. Sparkle uses the app-specific Keychain account `ph.devlin.MenubarExtension`, environment variable `SPARKLE_PUBLIC_KEY` and environment secret `SPARKLE_PRIVATE_KEY`. Back up the key securely. Existing installations depend on the original key. Repeating setup preserves a complete configuration. No release starts during setup.

Keep credentials out of chat, commits, issues and logs. The helper checks the presence of the settings. The release workflow validates the real credentials with Apple and verifies the signed update files before publication.

## Preflight on a Mac

1. Run `swift test` and `bash scripts/package.sh`. Copy the app from the resulting disk image to Applications.
2. Confirm onboarding, denial and approval of Accessibility. Check that neither missing permission nor quitting leaves original items hidden.
3. With several third-party menu bar apps open, hold Option and pull a highlighted icon down with the tray closed. Test cancelling by releasing Option first. Verify the original after the move, the shortcut badge for unverified moves, dragging back to the menu bar, and switching Option-drag off. Check Command-drag and recovery through **Reveal Originals**. Try a full menu bar, an external display and a display with a notch. Test **Restore Controls** and **Show Tray** after reopening from Applications.
4. Open and dismiss the tray with the arrow and shortcut. Drag across rows, enable names, restart one of the apps and relaunch Menubar Extension. Verify that the order survives and that each tile invokes the intended menu. Test a conflicting shortcut, cancellation and reset.
5. Switch on **Start at login** in Settings. Approve in Login Items if prompted. Sign out and back in. Confirm the app starts without a settings window. Disable the switch and confirm it no longer starts automatically.

## Publish a version

1. Update `VERSION` with a new three-part version and review `RELEASE_NOTES.md`. Verify the main branch and its macOS checks.
2. To publish from a commit on `main`, change `VERSION` or `RELEASE_NOTES.md` and use the exact commit message `Release vX.Y.Z` with the version from `VERSION`. That commit must pass **Verify Menubar Extension** before signing. To start a release manually after verifying the branch, run **Sign and publish Menubar Extension** from Actions on `main` with the exact tag. For example, run `gh workflow run release.yml --repo iamdevlinph/menubar-extension --ref main -f tag=v1.0.0`. Both paths refuse an existing tag or release.
3. The job builds universal packages, signs the app and its nested Sparkle components, notarizes and staples the app and DMG, verifies Gatekeeper, and signs and verifies the ZIP and feed. It compares the uploaded draft assets with the local files before publishing.
4. Verify the public DMG, ZIP and `appcast.xml` and install the DMG on a clean Mac. For later versions, check updating from the previous signed version. If publishing stops at a draft, inspect the draft and the logs before retrying. Keep a published tag immutable.
