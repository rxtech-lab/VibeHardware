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
leaf="$work/developer-id.pem"
password=$(openssl rand -hex 32)
echo "::add-mask::$password"
security create-keychain -p "$password" "$keychain"
echo "SIGNING_KEYCHAIN=$keychain" >> "$GITHUB_ENV"
security set-keychain-settings -lut 5400 "$keychain"
security unlock-keychain -p "$password" "$keychain"
trap 'rm -f "$certificate" "$leaf"' EXIT
printf %s "$BUILD_CERTIFICATE_BASE64" | base64 -D > "$certificate"
security import "$certificate" -P "$P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security -k "$keychain"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
# Make the chain discoverable before evaluating trust. Retain other workers' keychains.
python3 - "$keychain" <<'PY'
import shlex, subprocess, sys
cmd = ["security", "list-keychains", "-d", "user"]
paths = shlex.split(subprocess.check_output(cmd, text=True))
if sys.argv[1] not in paths:
    subprocess.run([*cmd, "-s", sys.argv[1], *paths], check=True)
PY

# Restrict selection to this import, even if the runner has other certificates with the same name.
valid_identities() {
  security find-identity -v -p codesigning "$keychain" |
    awk -v name="\"$DEVELOPER_ID\"" 'index($0, name) && !seen[$2]++ {print $2}'
}

identity=$(valid_identities)
if [[ -z "$identity" ]]; then
  if ! security find-certificate -c "$DEVELOPER_ID" -p "$keychain" > "$leaf"; then
    echo "::error::BUILD_CERTIFICATE_BASE64 lacks the expected Developer ID Application certificate. Check the team and SIGNING_CERTIFICATE_NAME." >&2
    exit 1
  fi

  # A P12 can contain just the leaf and private key. Supply the issuer without overriding trust.
  issuer=$(openssl x509 -in "$leaf" -noout -issuer -nameopt RFC2253)
  case "$issuer" in
    *",OU=G2,CN=Developer ID Certification Authority") intermediate=DeveloperIDCA-G2.cer ;;
    *",OU=Apple Certification Authority,CN=Developer ID Certification Authority") intermediate=DeveloperIDCA.cer ;;
    *) echo "::error::Unexpected issuer for Developer ID Application. Check BUILD_CERTIFICATE_BASE64." >&2; exit 1 ;;
  esac
  ca="$(xcode-select -p)/../SharedFrameworks/DVTFoundation.framework/Resources/$intermediate"
  if [[ -f "$ca" ]]; then
    echo "Retrying Developer ID validation with Xcode's $intermediate"
    security add-certificates -k "$keychain" "$ca" || echo "::warning::Could not add $intermediate. It may already be present."
    identity=$(valid_identities)
  else
    echo "::warning::Selected Xcode is missing $intermediate"
  fi
  if [[ -z "$identity" ]]; then
    openssl x509 -in "$leaf" -noout -issuer -dates >&2
    if security verify-cert -p codeSign -c "$leaf" -k "$keychain"; then
      echo "::error::Certificate verifies but no valid matching identity was found. Check the exact signing name and export the certificate with its private key." >&2
    else
      echo "::error::Developer ID certificate failed code signing validation. Check its validity dates and Apple intermediate certificate." >&2
    fi
    exit 1
  fi
fi
if [[ "$identity" == *$'\n'* ]]; then
  echo "::error::Multiple valid Developer ID identities match. Export only the intended certificate and private key in the P12." >&2
  exit 1
fi
if [[ ! "$identity" =~ ^[A-Fa-f0-9]{40}$ ]]; then
  echo "::error::Unexpected signing fingerprint from security find-identity." >&2
  exit 1
fi
echo "DEVELOPER_ID=$identity" >> "$GITHUB_ENV"
xcrun notarytool store-credentials vibehardware --keychain "$keychain" \
  --apple-id "$(printf %s "$APPLE_ID" | tr -d '\r\n')" \
  --password "$(printf %s "$APPLE_ID_PWD" | tr -d '\r\n')" \
  --team-id "$APPLE_TEAM_ID"
