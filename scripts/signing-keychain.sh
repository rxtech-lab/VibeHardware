#!/bin/bash
# Use one keychain per run, even when two workers share a Mac.
set -euo pipefail
umask 077
: "${BUILD_CERTIFICATE_BASE64:?}" "${P12_PASSWORD:?}" "${APPLE_ID:?}" "${APPLE_ID_PWD:?}"
[[ "$APPLE_TEAM_ID" == T7GYB573Y6 ]]
[[ "$DEVELOPER_ID" == "Developer ID Application: Rxlab LIMITED ($APPLE_TEAM_ID)" ]]
work=$(mktemp -d "$RUNNER_TEMP/vibehardware.XXXXXX")
keychain="$work/signing.keychain-db"
certificate="$work/identity.p12"
password=$(openssl rand -hex 32)
echo "::add-mask::$password"
security create-keychain -p "$password" "$keychain"
echo "SIGNING_KEYCHAIN=$keychain" >> "$GITHUB_ENV"
security set-keychain-settings -lut 5400 "$keychain"
security unlock-keychain -p "$password" "$keychain"
trap 'rm -f "$certificate"' EXIT
printf %s "$BUILD_CERTIFICATE_BASE64" | base64 -D > "$certificate"
security import "$certificate" -P "$P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security -k "$keychain"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
# Xcode may also see older, identically named certificates on a persistent worker.
identity=$(security find-identity -v -p codesigning "$keychain" |
  awk -v name="\"$DEVELOPER_ID\"" 'index($0, name) {print $2}')
if [[ ! "$identity" =~ ^[A-Fa-f0-9]{40}$ ]]; then
  echo "Expected exactly one matching Developer ID identity in the imported P12" >&2
  exit 1
fi
echo "DEVELOPER_ID=$identity" >> "$GITHUB_ENV"
# Add only this job's identity to Xcode's search list and retain other workers' keychains.
python3 - "$keychain" <<'PY'
import shlex, subprocess, sys
cmd = ["security", "list-keychains", "-d", "user"]
paths = shlex.split(subprocess.check_output(cmd, text=True))
if sys.argv[1] not in paths:
    subprocess.run([*cmd, "-s", sys.argv[1], *paths], check=True)
PY
xcrun notarytool store-credentials vibehardware --keychain "$keychain" \
  --apple-id "$(printf %s "$APPLE_ID" | tr -d '\r\n')" \
  --password "$(printf %s "$APPLE_ID_PWD" | tr -d '\r\n')" \
  --team-id "$APPLE_TEAM_ID"
