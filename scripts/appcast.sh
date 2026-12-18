#!/bin/bash
set -euo pipefail
: "${RELEASE_TAG:?Set RELEASE_TAG}" "${GITHUB_RUN_NUMBER:?Set GITHUB_RUN_NUMBER}"
: "${SPARKLE_PRIVATE_KEY:?Missing SPARKLE_PRIVATE_KEY}"
bin="${SPARKLE_BIN:-dist/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin}"
prefix="https://github.com/rxtech-lab/VibeHardware/releases/download/$RELEASE_TAG/"
# Give Sparkle only the stapled DMG, never the pre-notarization application.zip.
stage=$(mktemp -d "$PWD/dist/feed.XXXXXX")
cp dist/VibeHardware.md "$stage/VibeHardware.md"
ln dist/VibeHardware.dmg "$stage/VibeHardware.dmg"
key=$SPARKLE_PRIVATE_KEY
unset SPARKLE_PRIVATE_KEY
sparkle() {
  local command=$1
  shift
  printf '%s\n' "$key" | "$bin/$command" --ed-key-file - "$@"
}
sparkle generate_appcast --download-url-prefix "$prefix" --embed-release-notes \
  --full-release-notes-url "https://github.com/rxtech-lab/VibeHardware/releases/tag/$RELEASE_TAG" "$stage"
sparkle sign_update --verify "$stage/appcast.xml"
signature=$(python3 - "$stage" "$prefix" "$RELEASE_TAG" "$GITHUB_RUN_NUMBER" <<'PY'
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

directory, prefix, tag, build = sys.argv[1:]
path = Path(directory)
ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
item, = ET.parse(path / "appcast.xml").findall("./channel/item")
for field, expected in {
    "shortVersionString": tag[1:],
    "version": build,
    "hardwareRequirements": "arm64",
    "minimumSystemVersion": "26.0",
}.items():
    if item.findtext(ns + field) != expected:
        raise SystemExit(f"Unexpected Sparkle {field}")
notes = item.find("description")
expected_notes = (path / "VibeHardware.md").read_text().strip()
if not expected_notes or notes is None or notes.get(ns + "format") != "markdown" or (notes.text or "").strip() != expected_notes:
    raise SystemExit("Expected embedded Markdown release notes")
asset, = item.findall("enclosure")
if asset.get("url") != prefix + "VibeHardware.dmg" or int(asset.get("length")) != (path / "VibeHardware.dmg").stat().st_size:
    raise SystemExit("Unexpected update URL or size")
print(asset.attrib[ns + "edSignature"])
PY
)
sparkle sign_update --verify dist/VibeHardware.dmg "$signature"
mv "$stage/appcast.xml" dist/appcast.xml
