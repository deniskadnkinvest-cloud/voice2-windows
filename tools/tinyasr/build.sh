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
if [[ $(git -C "$source_dir" rev-parse HEAD) != "$revision" ]]; then
    echo "Check out TinyASR revision $revision first." >&2
    exit 2
fi

build_dir="$source_dir/target"
cargo build --manifest-path "$source_dir/Cargo.toml" --target-dir "$build_dir" \
    --release --features c-api
case $(uname -s) in
    Darwin) native_libraries=(-framework Security -framework SystemConfiguration -liconv) ;;
    Linux) native_libraries=(-ldl -lpthread -lm) ;;
    *) echo "Unsupported system." >&2; exit 2 ;;
esac

staging=$(mktemp -d "$output_dir/.tinyasr.XXXXXX")
trap 'rm -r "$staging"' EXIT
for model in en-ru-uk.tzf silero_vad.onnx; do
    curl --fail --silent --show-error --location --retry 2 \
        "https://raw.githubusercontent.com/dkaraush/tinyasr/$revision/models/$model.gz" |
        gzip -dc > "$staging/$model"
done
cc -std=c11 -O2 -Wall -Wextra -Werror -I "$source_dir/include" "$here/stream.c" \
    "$build_dir/release/libtinyasr.a" "${native_libraries[@]}" -o "$staging/tinyasr-stream"
"$staging/tinyasr-stream" "$staging/en-ru-uk.tzf" "$staging/silero_vad.onnx" </dev/null
mv "$staging/en-ru-uk.tzf" "$staging/silero_vad.onnx" "$staging/tinyasr-stream" "$output_dir/"
