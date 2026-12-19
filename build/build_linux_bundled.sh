#!/usr/bin/env bash
# Produce a local Linux x86_64 bundle, never a GitHub release.
set -euo pipefail

lite=false
if [[ "${1:-}" == "--lite" ]]; then lite=true; shift; fi
if [[ ( "$lite" == false && $# != 4 ) || ( "$lite" == true && $# != 3 ) ]]; then
    echo "Usage: $0 GODOT_4_7_1 RUNTIME_TAR_GZ MODEL_GGUF NEW_OUTPUT_DIR" >&2
    echo "       $0 --lite GODOT_4_7_1 RUNTIME_TAR_GZ NEW_OUTPUT_DIR" >&2
    exit 2
fi
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
godot="$(realpath -- "$1")"
archive="$(realpath -- "$2")"
if "$lite"; then
    output="$(realpath -m -- "$3")"
else
    model="$(realpath -- "$3")"
    output="$(realpath -m -- "$4")"
fi
[[ "$(uname -m)" == x86_64 && "$("$godot" --version)" == 4.7.1.stable.* ]] || { echo "Expected x86_64 and Godot 4.7.1-stable" >&2; exit 2; }
[[ ! -e "$output" ]] || { echo "Refusing to overwrite an existing output directory" >&2; exit 2; }
if ! "$lite"; then
    [[ "$(stat -c %s -- "$model")" == 1282439264 && "$(head -c 4 -- "$model")" == GGUF ]] || { echo "Bundled model size or header mismatch" >&2; exit 2; }
    printf '%s  %s\n' 'd2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5' "$model" | sha256sum --strict -c -
fi
printf '%s  %s\n' '20bc773e5520fd593df1cd7f51d9845f4b7e565296fbda940db739727358ba83' "$archive" | sha256sum --strict -c -
parent="$(dirname -- "$output")"
mkdir -p -- "$parent"
stage="$(mktemp -d "$parent/.trenvoq-linux.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
mkdir -p "$stage/core_runtime/engine" "$stage/.engine-extract"
tar -xzf "$archive" --strip-components=1 -C "$stage/.engine-extract"
cp -a "$stage/.engine-extract/llama-server" "$stage/.engine-extract/LICENSE" "$stage/.engine-extract/"*.so* "$stage/core_runtime/engine/"
if "$lite"; then
    install -m 755 -- "$root/build/launch_linux_lite.sh" "$stage/Запустить TRENVOQ AI.sh"
else
    cp -- "$model" "$stage/core_runtime/engine/aurorafox-core.gguf"
fi
rm -rf -- "$stage/.engine-extract"
"$stage/core_runtime/engine/llama-server" --version
"$godot" --headless --path "$root" --export-release "Linux Desktop" "$stage/TRENVOQ_AI.x86_64"
test -x "$stage/TRENVOQ_AI.x86_64"
mv -T -- "$stage" "$output"
echo "Linux bundle ready: $output/TRENVOQ_AI.x86_64"
