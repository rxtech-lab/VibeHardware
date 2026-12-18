# VibeHardware Mac releases

## Run a release

Open [Create Release](https://github.com/rxtech-lab/VibeHardware/actions/workflows/release.yml) and choose **Run workflow** on `main`. Leave **Publish** off for a full verification run. This still signs the app, submits the app and disk image separately to Apple, staples and validates both tickets, checks Gatekeeper and verifies both Sparkle signatures. It creates no tag, release or downloadable artifact.

The first automatic version is `v1.0.0`. After that, a breaking change bumps the major version, `feat` bumps the minor version and `fix`, `perf` or `revert` bumps the patch. Set `next_version` to a newer stable version such as `1.2.3` to override. The workflow run number is the Sparkle build number. Keep this workflow's run numbering continuous.

Use `release_notes` to describe the changes in Markdown. If left blank, the workflow lists non-merge commit subjects since the previous stable tag. The same text appears on GitHub and inside the signed Sparkle update dialog.

Select **Publish** for a new run when ready. The workflow checks that the verified SHA is still the tip of `main`, creates the GitHub release, then deploys its signed feed to GitHub Pages.

- [VibeHardware.dmg](https://github.com/rxtech-lab/VibeHardware/releases/latest/download/VibeHardware.dmg) installs the Apple silicon app on macOS 26 or later.
- [appcast.xml](https://update.vibehardware.dev/appcast.xml) is the stable signed feed. Before the first publication it contains no updates. Keep both GitHub release assets intact.

To restore the site, run [Deploy Sparkle updates](../.github/workflows/updates.yml) on `main`. It verifies the latest stable release feed against the app’s public key. Only before the first release does it use the signed empty feed in `Resources/Updates`. Keep Pages configured for GitHub Actions with custom domain `update.vibehardware.dev` and a DNS-only CNAME to `rxtech-lab.github.io`.

To test an upgrade, install a published build in Applications. After publishing a newer build, choose **VibeHardware → Check for Updates…** and verify the installed version after relaunch. Release builds check in the background on launch and on Sparkle’s schedule. **VibeHardware → Automatically Check for Updates** controls this preference. Manual checks remain available when automatic checks are off. Debug builds skip the updater. The iPhone target does not link Sparkle.

## CI and signing

[Check](../.github/workflows/check.yml) runs on pull requests and pushes to main, and is reused by Create Release. The `test` job requires both Apple and web checks. Internal Apple jobs use the organization's `self-hosted`, `macOS`, `ARM64`, `regular` runners. Fork pull requests use a GitHub-hosted Mac. Install Xcode with macOS 26 and iOS support and select it on both regular workers. The website runs on Ubuntu.

Configure the following in [Actions settings](https://github.com/rxtech-lab/VibeHardware/settings/secrets/actions). Keep the Apple credentials, application signing identity and team together. Only the manual release workflow uses these values.

| Setting | Type | Purpose |
| --- | --- | --- |
| `APPLE_ID`, `APPLE_ID_PWD` | Secrets | Apple account and app-specific password for notarytool |
| `APPLE_TEAM_ID` | Secret | Rxlab LIMITED team `T7GYB573Y6` |
| `SIGNING_CERTIFICATE_NAME` | Secret | `Developer ID Application: Rxlab LIMITED (T7GYB573Y6)` |
| `BUILD_CERTIFICATE_BASE64`, `P12_PASSWORD` | Secrets | Base64-encoded encrypted Developer ID application identity and its export password |
| `SPARKLE_PRIVATE_KEY` | Secret | Sparkle Ed25519 private key for VibeHardware |
| `SPARKLE_PUBLIC_ED_KEY` | Variable | Must match the base64 public key pinned in project.yml and Apps/Mac/Info.plist |

Each Mac release uses a temporary Keychain for the signing identity and notary credentials. The workflow deletes it even after a failed build. The app uses hardened runtime with audio input. It has no iCloud or Associated Domains profile requirement.

If import succeeds but macOS finds no valid signing identity, the script retries with the matching Developer ID intermediate from the selected Xcode installation. It still requires one valid fingerprint in the temporary Keychain. If validation fails, check the issuer and dates in the log and confirm that `xcode-select -p` points to the full Xcode installation. For a missing or ambiguous identity, export only the specified Developer ID Application certificate and its private key as an encrypted P12, then update `BUILD_CERTIFICATE_BASE64` and `P12_PASSWORD` together.

The dedicated Sparkle key uses Keychain account `com.rxlab.VibeHardware`. Check the public key with Sparkle's `generate_keys --account com.rxlab.VibeHardware -p` before replacing a secret. Keep a secured backup. Existing installations trust that key, so follow [Sparkle's key rotation procedure](https://sparkle-project.org/documentation/#rotating-signing-keys) before changing it. The release script uses the Sparkle tools from the pinned Swift package.
