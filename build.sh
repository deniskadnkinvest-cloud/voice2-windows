#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ ${1:-} == --update-installed ]]; then
    shift
    exec bash tools/macos/update-installed.sh "$@"
fi

if [[ $# != 0 ]]; then
    printf 'Usage: %s [--update-installed [SIGNED_CANDIDATE.app]]\n' "$0" >&2
    exit 2
fi
exec bash tools/macos/update-installed.sh
