#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
work=$(mktemp -d /tmp/voicetut-streaming-test.XXXXXX)
trap 'rm -r "$work"' EXIT
app="$work/StallFixture.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources/tinyasr"
cp Sources/VoiceTuT/Info.plist "$app/Contents/Info.plist"
touch "$app/Contents/Resources/tinyasr/en-ru-uk.tzf" "$app/Contents/Resources/tinyasr/silero_vad.onnx"
helper="$app/Contents/Helpers/tinyasr-stream"
cat > "$helper" <<'HELPER'
#!/bin/sh
# The worker exits, but another process keeps its output pipe open.
if [ "${VOICETUT_TEST_HELPER:-}" = success ]; then
    printf '%s\n' '[{"type":"commit","words":[{"text":"test"},{"text":"result"}]}]'
else
    /bin/sleep 3 &
fi
HELPER
chmod +x "$helper"
test_bin="$app/Contents/MacOS/VoiceTuT"
xcrun swiftc -swift-version 5 -warnings-as-errors Sources/VoiceTuT/StreamingRecognition.swift \
    tools/macos/tests/StreamingRecognitionRegression.swift -o "$test_bin"
"$test_bin"
"$test_bin" --cancel
VOICETUT_TEST_HELPER=success "$test_bin" --success
