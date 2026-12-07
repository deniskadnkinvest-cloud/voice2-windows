#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 ]]; then
    echo "Usage: $0 TINYASR_CHECKOUT OUTPUT_DIRECTORY" >&2
    exit 2
fi

source_dir=$(cd "$1" && pwd)
mkdir -p "$2"
output_dir=$(cd "$2" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
revision=70dc7786290e6481693242ab9f296b6e446576e1
if [[ -r "$source_dir/SOURCE_REVISION" ]]; then
    source_revision=$(cat "$source_dir/SOURCE_REVISION")
else
    source_revision=$(git -C "$source_dir" rev-parse HEAD)
fi
if [[ $source_revision != "$revision" ]]; then
    echo "Use TinyASR source revision $revision." >&2
    exit 2
fi

build_dir="$source_dir/target"
case $(uname -s) in
    Darwin)
        export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-14.0}
        native_libraries=(-framework Security -framework SystemConfiguration -liconv)
        ;;
    Linux) native_libraries=(-ldl -lpthread -lm) ;;
    *) echo "Unsupported system." >&2; exit 2 ;;
esac
cargo build --manifest-path "$source_dir/Cargo.toml" --target-dir "$build_dir" \
    --release --features c-api

staging=$(mktemp -d "$output_dir/.tinyasr.XXXXXX")
trap 'rm -r "$staging"' EXIT
for model in en-ru-uk.tzf silero_vad.onnx; do
    if [[ -r "$source_dir/models/$model.gz" ]]; then
        gzip -dc "$source_dir/models/$model.gz" > "$staging/$model"
    else
        curl --fail --silent --show-error --location --retry 2 \
            "https://raw.githubusercontent.com/dkaraush/tinyasr/$revision/models/$model.gz" |
            gzip -dc > "$staging/$model"
    fi
done
cc -std=c11 -O2 -Wall -Wextra -Werror -I "$source_dir/include" "$here/stream.c" \
    "$build_dir/release/libtinyasr.a" "${native_libraries[@]}" -o "$staging/tinyasr-stream"
"$staging/tinyasr-stream" "$staging/en-ru-uk.tzf" "$staging/silero_vad.onnx" </dev/null
mv "$staging/en-ru-uk.tzf" "$staging/silero_vad.onnx" "$staging/tinyasr-stream" "$output_dir/"
cp "$source_dir/LICENSE" "$output_dir/LICENSE"
cp "$source_dir/README.md" "$output_dir/README-upstream.md"
if [[ -r "$source_dir/LICENSE-Silero" ]]; then
    cp "$source_dir/LICENSE-Silero" "$output_dir/LICENSE-Silero"
else
    curl --fail --silent --show-error --location --retry 2 \
        "https://raw.githubusercontent.com/snakers4/silero-vad/master/LICENSE" -o "$output_dir/LICENSE-Silero"
fi
