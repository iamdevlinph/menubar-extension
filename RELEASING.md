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
3. With several third-party menu bar apps open, hold Option and move the pointer across the menu bar. Confirm that there are no highlights or automatic tray openings. In **Menu Bar Layout**, drag between rows and reorder within both rows. Drop outside to cancel. Verify only items to the right of the chevron remain visible after Done. Reopen the editor without revealing the hidden group. Check that the rows refresh after native moves and test the same move from the context menu. A failed move should explain the problem without adding a shortcut. Check Use menu bar icons with Screen Recording granted, denied and revoked. Verify fallback artwork, system controls and refreshed icons after relaunch. Try a crowded menu bar, an external display and a display with a notch. Test **Restore Controls** and **Show Tray** after reopening from Applications.
4. Check that the two rows scroll independently, stay icon-only at narrow widths and remember the window size. Hover for names and check VoiceOver actions. Relaunch the app and restart a tray app to verify order. Open and dismiss the tray with the arrow and shortcut, verify left and right clicks in the dropdown, confirm the originals hide again after the menu closes and check that the old name preference is ignored. Test a conflicting shortcut, cancellation and reset.
5. Switch on **Start at login** in Settings. Approve in Login Items if prompted. Sign out and back in. Confirm the app starts without a settings window. Disable the switch and confirm it no longer starts automatically.

## Release locally on the maintainer’s Mac

Use Python 3.9 or later, the existing Developer ID Application identity, the `MenubarExtension-release` notarytool profile and the original Sparkle Keychain account. The script builds a clean archive of the reviewed commit on remote main. Include `[skip ci]` in the commit message to avoid triggering GitHub Actions on push.

After the preflight checks above, run these commands from the repository root with the reviewed commit checked out.

```sh
version=$(cat VERSION)
commit=$(git rev-parse HEAD)
python3 release-local.py "$version" verify --commit "$commit"
python3 release-local.py "$version" full --commit "$commit"
```

`verify` stops before draft creation. `full` publishes after verifying the draft downloads. Rerun the same command to resume from checkpoints in `dist/local/v$version/state`. Final assets and checksums are in `dist/local/v$version/`.

To recheck the latest published release after main advances, use its tag. For example, while v1.0.4 is latest, run `python3 release-local.py 1.0.4 public --commit "$(git rev-parse 'v1.0.4^{commit}')"`.

## Publish through GitHub Actions

1. Update `VERSION` with a new three-part version and review `RELEASE_NOTES.md`. Verify the main branch and its macOS checks.
2. To publish from a commit on `main`, change `VERSION` or `RELEASE_NOTES.md` and use the exact commit message `Release vX.Y.Z` with the version from `VERSION`. That commit must pass **Verify Menubar Extension** before signing. To start a release manually after verifying the branch, run **Sign and publish Menubar Extension** from Actions on `main` with the exact tag. For example, run `gh workflow run release.yml --repo iamdevlinph/menubar-extension --ref main -f tag=v1.0.0`. Both paths refuse an existing tag or release.
3. The job builds universal packages, signs the app and its nested Sparkle components, notarizes and staples the app and DMG, verifies Gatekeeper, and signs and verifies the ZIP and feed. It compares the uploaded draft assets with the local files before publishing.
4. Verify the public DMG, ZIP and `appcast.xml` and install the DMG on a clean Mac. For later versions, check updating from the previous signed version. If publishing stops at a draft, inspect the draft and the logs before retrying. Keep a published tag immutable.
