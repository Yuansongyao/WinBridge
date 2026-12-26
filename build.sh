#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
target="${1:-$PWD/成品}/Win小桥.app"
if [[ -e "$target" ]]; then echo "已有成品，请另选输出目录。"; exit 1; fi
mkdir -p "$(dirname "$target")"
tmp="$(mktemp -d "$(dirname "$target")/.build.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Win小桥.app"
mkdir -p "$tmp/Bridge.iconset" "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp inspect_zip.py pair_review.py mac_api.py check_portable.ps1 "$app/Contents/Resources/"
bundle_archive() {
    local file="$app/Contents/Resources/$1"
    if [[ -n "${RUNTIME_ARCHIVES:-}" ]]; then
        cp "$RUNTIME_ARCHIVES/$1" "$file"
    else
        /usr/bin/curl --proto '=https' --fail --location --retry 2 --retry-all-errors -o "$file" "$2"
    fi
    echo "$3  $file" | /usr/bin/shasum -a 256 -c -
}
bundle_archive wine.tar.xz https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.23/wine-devel-11.23-macos-x64.tar.xz 65b8b5c9a3efce2c9048e3f1210d2e16800266fd641b4ed608a74332fad23a40
bundle_archive powershell.tar.gz https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/powershell-7.7.1-osx-arm64.tar.gz 3f52dfa9246041c054f5014f43662e0823c25ad4a0e61401c878ad15b7863e27
bundle_archive python.tar.gz https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.12.16%2B20261215-aarch64-apple-darwin-install_only.tar.gz 8f49cf65aeaf5f9e412ba809c8fd298bdd062e51995dcbe68fc566d70495ead4
bundle_archive node.tar.gz https://nodejs.org/dist/v24.24.0/node-v24.24.0-darwin-arm64.tar.gz a729e07b7a04780eaf657544ab0a6d6c25a64a06f835cbc4caf50d9fe4126e14
bundle_archive go.tar.gz https://go.dev/dl/go1.27.5.darwin-arm64.tar.gz fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0
bundle_archive electron.zip https://github.com/electron/electron/releases/download/v45.8.2/electron-v45.8.2-darwin-arm64.zip 4b70082b29acbb746d1a0d4f20290ca7f988f2c07a29a2082b2b3b88bac79b1e
bundle_archive sparkle.tar.xz https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-2.11.1.tar.xz d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
bundle_archive pefile.whl https://files.pythonhosted.org/packages/54/16/12b82f791c7f50ddec566873d5bdd245baa1491bac11d15ffb98aecc8f8b/pefile-2024.8.26-py3-none-any.whl 76f8b485dcd3b1bb8166f1128d395fa3d87af26360c2358fb75b80019b957c6f
unzip -p "$app/Contents/Resources/pefile.whl" '*/LICENSE' > "$app/Contents/Resources/pefile-LICENSE.txt"
mkdir -p "$app/Contents/Frameworks"
tar -xf "$app/Contents/Resources/sparkle.tar.xz" -C "$tmp" ./Sparkle.framework ./LICENSE
mv "$tmp/Sparkle.framework" "$app/Contents/Frameworks/"
mv "$tmp/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
mv "$app/Contents/Resources/sparkle.tar.xz" "$tmp/"
if [[ -n "${WINBRIDGE_UPDATE_FEED:-}" || -n "${WINBRIDGE_UPDATE_KEY:-}" ]]; then
    plutil -insert SUFeedURL -string "$WINBRIDGE_UPDATE_FEED" "$app/Contents/Info.plist"
    plutil -insert SUPublicEDKey -string "$WINBRIDGE_UPDATE_KEY" "$app/Contents/Info.plist"
fi
xcrun swiftc -parse-as-library Mark.swift Tools/Icon.swift -o "$tmp/RenderIcon"
"$tmp/RenderIcon" "$tmp/Bridge.iconset"
iconutil -c icns "$tmp/Bridge.iconset" -o "$app/Contents/Resources/Bridge.icns"
xcrun swiftc -parse-as-library -target arm64-apple-macos14.0 -O -F "$app/Contents/Frameworks" \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks ./*.swift -o "$app/Contents/MacOS/WinBridge"
/usr/bin/codesign --sign - --force --timestamp=none "$app"
mv "$app" "$target"
echo "$target"
