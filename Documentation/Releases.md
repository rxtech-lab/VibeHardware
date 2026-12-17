# VibeHardware Mac releases

## Run a release

Open [Create Release](https://github.com/rxtech-lab/VibeHardware/actions/workflows/release.yml) and choose **Run workflow** on `main`. Leave **Publish** off for a full verification run. This still signs the app, submits the app and disk image separately to Apple, staples and validates both tickets, checks Gatekeeper and verifies both Sparkle signatures. It creates no tag, release or downloadable artifact.

The first automatic version is `v1.0.0`. After that, a breaking change bumps the major version, `feat` bumps the minor version and `fix`, `perf` or `revert` bumps the patch. Set `next_version` to a newer stable version such as `1.2.3` to override. The workflow run number is the Sparkle build number. Keep this workflow's run numbering continuous.

Select **Publish** for a new run when ready. The workflow checks that the verified SHA is still the tip of `main`, then creates a GitHub release containing both files.

- [VibeHardware.dmg](https://github.com/rxtech-lab/VibeHardware/releases/latest/download/VibeHardware.dmg) installs the Apple silicon app on macOS 26 or later.
- [appcast.xml](https://github.com/rxtech-lab/VibeHardware/releases/latest/download/appcast.xml) is the stable signed feed. The enclosure points at the same release's versioned DMG. These links become available after the first publication. Keep both assets intact.

To test an upgrade, install a published build in Applications. After publishing a newer build, choose **VibeHardware → Check for Updates…** and verify the installed version after relaunch. Debug builds and Release builds without a valid public key and HTTPS feed skip the updater. The iPhone target does not link Sparkle.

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
| `SPARKLE_PUBLIC_ED_KEY` | Variable | Corresponding base64 public key embedded in the Mac app |

Each Mac release uses a temporary Keychain for the signing identity and notary credentials. The workflow deletes it even after a failed build. The app uses hardened runtime with audio input. It has no iCloud or Associated Domains profile requirement.

The dedicated Sparkle key uses Keychain account `com.rxlab.VibeHardware`. Check the public key with Sparkle's `generate_keys --account com.rxlab.VibeHardware -p` before replacing a secret. Keep a secured backup. Existing installations trust that key, so follow [Sparkle's key rotation procedure](https://sparkle-project.org/documentation/#rotating-signing-keys) before changing it. The release script uses the Sparkle tools from the pinned Swift package.
