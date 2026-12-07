#!/bin/bash
set -euo pipefail
candidate=${1:-}
if [[ -n $candidate && $candidate != /* ]]; then candidate="$PWD/$candidate"; fi
cd "$(dirname "$0")/../.."

installed=/Applications/VoiceTuT.app
bundle_id=com.voicetut.local
work=$(mktemp -d /tmp/voicetut-update.XXXXXX)
restore=false
fresh=false

cleanup() {
    if "$restore"; then
        if [[ -d "$work/original.app" ]]; then
            if [[ -d "$installed" ]]; then mv "$installed" "$work/failed.app"; fi
            mv "$work/original.app" "$installed"
            open "$installed"
        elif "$fresh" && [[ ! -e "$work/candidate.app" && -d "$installed" ]]; then
            mv "$installed" "$work/failed.app"
        fi
    fi
    rm -r "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

requirement() { codesign -d -r- "$1" 2>&1 | sed -n '/^designated/p'; }
if [[ -n $candidate ]]; then
    ditto --norsrc --noextattr "$candidate" "$work/candidate.app"
else
    VOICETUT_CODESIGN_IDENTITY=Voice2Dev bash tools/macos/build-app.sh "$work/candidate.app"
fi

candidate="$work/candidate.app"
codesign --verify --deep --strict "$candidate"
plist="$candidate/Contents/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = "$bundle_id"
test "$(/usr/libexec/PlistBuddy -c 'Print :VoiceTuTCommit' "$plist")" = "$(git rev-parse HEAD)"
runtime="$candidate/Contents/Resources/tinyasr"
"$candidate/Contents/Helpers/tinyasr-stream" "$runtime/en-ru-uk.tzf" "$runtime/silero_vad.onnx" </dev/null

if [[ -d $installed ]]; then
    codesign --verify --strict "$installed"
    old_requirement=$(requirement "$installed")
    test -n "$old_requirement"
    test "$old_requirement" = "$(requirement "$candidate")"
fi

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

if [[ ! -d $installed ]]; then fresh=true; fi
restore=true
if [[ -d $installed ]]; then mv "$installed" "$work/original.app"; fi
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
