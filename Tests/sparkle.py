"""Offline Sparkle verification. Use an ephemeral test key, never the publisher's keychain."""
import base64
import os
import plistlib
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile


def check(tool, archive):
    key = base64.b64encode(os.urandom(32)) + b"\n"

    def sign(*args, valid=True):
        result = subprocess.run([tool, "--ed-key-file", "-", *args], input=key, capture_output=True)
        if (result.returncode == 0) != valid:
            raise RuntimeError("Unexpected Sparkle verification result")
        return result.stdout.decode().strip()

    signature = sign("-p", archive)
    sign("--verify", archive, signature)
    with zipfile.ZipFile(archive) as package:
        name = next(n for n in package.namelist() if n.endswith(".app/Contents/Info.plist") and n.count("/") == 2)
        build = int(plistlib.loads(package.read(name))["CFBundleVersion"])
    with tempfile.TemporaryDirectory() as tmp:
        feed = Path(tmp) / "appcast.xml"
        feed.write_text(f'''<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><title>WinBridge</title><sparkle:bundleIdentifier>local.winbridge.builder</sparkle:bundleIdentifier>
<item><sparkle:version>{build}</sparkle:version>
<enclosure url="https://example.invalid/WinBridge-mac.zip" type="application/octet-stream"
 length="{archive.stat().st_size}" sparkle:edSignature="{signature}"/></item></channel></rss>
''', encoding="utf-8")
        sign(feed)
        sign("--verify", feed)
        feed.write_bytes(feed.read_bytes().replace(b"WinBridge-mac.zip", b"WinBridge-win.exe"))
        sign("--verify", feed, valid=False)
        changed = Path(tmp) / "changed.zip"
        with archive.open("rb") as source:
            changed.write_bytes(source.read(4096))
        sign("--verify", changed, signature, valid=False)
    print("PASS Sparkle SDK: signed archive and feed accepted, truncated archive and modified feed rejected")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
