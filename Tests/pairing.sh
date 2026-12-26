#!/bin/bash
set -euo pipefail
app="$(cd "$1" && pwd)"
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
python3 -I -B Tests/pair_cases.py "$tmp/samples"
core=(Bridge.swift WindowsSupport.swift Pairing.swift Source.swift Desktop.swift GitHub.swift)
xcrun swiftc -parse-as-library "${core[@]}" SourceUpdate.swift Tests/PairingChecks.swift -o "$tmp/check"
"$tmp/check" "$app" "$tmp/samples"
for file in inspect_zip.py pair_review.py pefile.whl; do
    cp "$app/Contents/Resources/$file" "$tmp/"
done
xcrun swiftc -parse-as-library "${core[@]}" Model.swift Tests/DropChecks.swift -o "$tmp/drop"
"$tmp/drop" "$tmp/samples"
