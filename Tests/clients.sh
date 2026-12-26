#!/bin/bash
set -eu
app="$(cd "$1" && pwd)"
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
python3 -I -B Tests/clients.py "$tmp/samples" "${2:-}"
xcrun swiftc -parse-as-library Bridge.swift WindowsSupport.swift Pairing.swift Source.swift Desktop.swift GitHub.swift SourceUpdate.swift Tests/Clients.swift -o "$tmp/test"
"$tmp/test" "$app" "$tmp/samples"
