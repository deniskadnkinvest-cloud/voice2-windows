#!/bin/bash
set -euo pipefail

if [[ $# != 1 ]]; then
    printf 'Usage: %s OUTPUT.app\n' "$0" >&2
    exit 2
fi

app=$1
[[ $app = /* ]] || app="$PWD/$app"
cd "$(dirname "$0")/../.."
[[ ! -e $app && $(uname -m) == arm64 ]]
runtime=${VOICETUT_TINYASR_DIR:-"$HOME/Library/Application Support/VoiceTuT/tinyasr"}
sign=${VOICETUT_CODESIGN_IDENTITY:-}
if [[ -z $sign ]]; then
    if security find-identity -v -p codesigning | grep -q '"Voice2Dev"'; then
        sign=Voice2Dev
    else
        sign=-
    fi
fi
commit=$(git rev-parse HEAD)
if [[ -n $(git status --porcelain -- Sources/VoiceTuT Resources/macOS tools/macos/build-app.sh) ]]; then
    commit="$commit (local changes)"
fi

contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$contents/Resources/tinyasr"
xcrun swiftc -O -swift-version 5 -warnings-as-errors -target arm64-apple-macosx14.0 \
    Sources/VoiceTuT/*.swift -o "$contents/MacOS/VoiceTuT"
cp -X Sources/VoiceTuT/Info.plist "$contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :VoiceTuTCommit string $commit" "$contents/Info.plist"
cp -X Resources/macOS/VoiceTuT.icns Resources/macOS/VoiceTuT-Planet.jpg "$contents/Resources/"
cp -X "$runtime/tinyasr-stream" "$contents/Helpers/"
cp -X "$runtime/en-ru-uk.tzf" "$runtime/silero_vad.onnx" "$contents/Resources/tinyasr/"
for notice in LICENSE LICENSE-Silero README-upstream.md; do
    if [[ -r "$runtime/$notice" ]]; then cp -X "$runtime/$notice" "$contents/Resources/tinyasr/"; fi
done
xcrun lipo -verify_arch arm64 "$contents/Helpers/tinyasr-stream"
codesign --force --sign "$sign" "$contents/Helpers/tinyasr-stream"
"$contents/Helpers/tinyasr-stream" "$contents/Resources/tinyasr/en-ru-uk.tzf" \
    "$contents/Resources/tinyasr/silero_vad.onnx" </dev/null
codesign --force --sign "$sign" --entitlements VoiceTuT.entitlements "$app"
codesign --verify --deep --strict "$app"
