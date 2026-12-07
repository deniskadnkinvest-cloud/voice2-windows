#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."

installed=/Applications/VoiceTuT.app
bundle_id=com.voicetut.local
helper="$HOME/Library/Application Support/VoiceTuT/tinyasr"
model="$HOME/Library/Application Support/VoiceTuT/models/ggml-large-v3-turbo.bin"
work=$(mktemp -d /tmp/voicetut-update.XXXXXX)
restore=false

cleanup() {
    if "$restore" && [ -d "$work/original.app" ]; then
        if [ -d "$installed" ]; then mv "$installed" "$work/failed.app"; fi
        mv "$work/original.app" "$installed"
        open "$installed"
    fi
    rm -r "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

codesign --verify --strict "$installed"
test -x "$installed/Contents/Resources/whisper-cli"
test -r "$model"
codesign --verify --strict "$helper/tinyasr-stream"
"$helper/tinyasr-stream" "$helper/en-ru-uk.tzf" "$helper/silero_vad.onnx" </dev/null

cp -cR "$installed" "$work/candidate.app"
xcrun swiftc -O -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path "$work/cache" Sources/VoiceTuT/*.swift -o "$work/VoiceTuT"
mv "$work/VoiceTuT" "$work/candidate.app/Contents/MacOS/VoiceTuT"
cp -X Resources/macOS/VoiceTuT.icns Resources/macOS/VoiceTuT-Planet.jpg "$work/candidate.app/Contents/Resources/"
plist="$work/candidate.app/Contents/Info.plist"
if ! /usr/libexec/PlistBuddy -c 'Set :CFBundleIconFile VoiceTuT.icns' "$plist" 2>/dev/null; then
    /usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string VoiceTuT.icns' "$plist"
fi
plutil -lint "$plist"

codesign --force --sign Voice2Dev --entitlements VoiceTuT.entitlements "$work/candidate.app"
codesign --verify --strict "$work/candidate.app"
requirement() { codesign -d -r- "$1" 2>&1 | sed -n '/^designated/p'; }
old_requirement=$(requirement "$installed")
test -n "$old_requirement"
test "$old_requirement" = "$(requirement "$work/candidate.app")"

running_pid() { lsappinfo info -only pid -app "$bundle_id" | sed -n 's/^"pid"=//p'; }
pid=$(running_pid)
if [ -n "$pid" ]; then
    kill -TERM "$pid"
    for attempt in 1 2 3 4 5; do
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        sleep 1
    done
    if kill -0 "$pid" 2>/dev/null; then exit 1; fi
fi

restore=true
mv "$installed" "$work/original.app"
mv "$work/candidate.app" "$installed"
codesign --verify --strict "$installed"
open "$installed"
for attempt in 1 2 3 4 5; do
    started_pid=$(running_pid)
    if [ -n "$started_pid" ]; then
        sleep 1
        if [ "$(running_pid)" != "$started_pid" ]; then continue; fi
        restore=false
        printf 'VoiceTuT updated and running.\n'
        exit 0
    fi
    sleep 1
done
exit 1
