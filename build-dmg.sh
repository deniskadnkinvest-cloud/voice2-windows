#!/bin/bash
set -euo pipefail

out=${1:-"$PWD/VoiceTuT-Installer.dmg"}
[[ $out = /* ]] || out="$PWD/$out"
[[ ! -e $out ]]
cd "$(dirname "$0")"
runtime=${VOICETUT_TINYASR_DIR:-"$HOME/Library/Application Support/VoiceTuT/tinyasr"}
test -r "$runtime/LICENSE"
test -r "$runtime/LICENSE-Silero"
test -r "$runtime/README-upstream.md"
work=$(mktemp -d /tmp/voicetut-dmg.XXXXXX)
trap 'rm -r "$work"' EXIT

mkdir "$work/disk"
bash tools/macos/build-app.sh "$work/disk/VoiceTuT.app"
ln -s /Applications "$work/disk/Applications"
hdiutil create -volname VoiceTuT -srcfolder "$work/disk" -fs HFS+ -format UDZO "$out"
hdiutil verify "$out"
