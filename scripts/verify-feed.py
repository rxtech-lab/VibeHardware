"""Check the exact Sparkle XML bytes against the public key shipped in the Mac app."""
import base64
import plistlib
import re
import sys
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

info = plistlib.loads(Path("Apps/Mac/Info.plist").read_bytes())
key = Ed25519PublicKey.from_public_bytes(base64.b64decode(info["SUPublicEDKey"], validate=True))
feed = Path(sys.argv[1]).read_bytes()
signature = re.search(rb"<!-- sparkle-signatures:\nedSignature: (\S+)\nlength: (\d+)\n-->\s*\Z", feed)
if not signature or signature.start() != int(signature[2]):
    raise SystemExit("Missing or invalid Sparkle feed signature block")
key.verify(base64.b64decode(signature[1], validate=True), feed[:signature.start()])
