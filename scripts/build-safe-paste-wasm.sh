#!/usr/bin/env bash
# Builds the safe paste engine for WebAssembly and shrinks it: about 52 MB become 15 MB, 5 MB in
# transit. The result is not kept in git.
#
#   ./scripts/build-safe-paste-wasm.sh [output directory]     default: extension/engine
#
# Needs Swift 6.1 with the Swift SDK of the same version for WebAssembly
# (https://github.com/swiftwasm/swift/releases/tag/swift-wasm-6.1-RELEASE), Node.js 20 or newer and
# `wasm-opt` from Binaryen (`npm install binaryen`).
#
# Environment:
#   SWIFT       command that runs Swift (default `swift`), for example
#               "docker exec -w $PWD/portable swift61 swift"
#   SWIFT_SDK   default 6.1-RELEASE-wasm32-unknown-wasi
#   SCRATCH     build directory (default portable/.build/wasm)
#   WASM_OPT    path of wasm-opt (default: from PATH)
#   WASM_INPUT  shrink this file instead of building one
#   NATIVE      a native safe-paste-engine; when set, the answers of both are compared
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
output="${1:-$root/extension/engine}"
scratch="${SCRATCH:-$root/portable/.build/wasm}"
input="${WASM_INPUT:-}"

if [[ -z "$input" ]]; then
    # shellcheck disable=SC2086  # SWIFT may be a command with arguments
    (cd "$root/portable" && ${SWIFT:-swift} build -c release \
        --swift-sdk "${SWIFT_SDK:-6.1-RELEASE-wasm32-unknown-wasi}" \
        --scratch-path "$scratch" --product safe-paste-engine)
    input="$scratch/release/safe-paste-engine.wasm"
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
node "$root/extension/tools/trim-icu.mjs" "$input" "$work/trimmed.wasm"

# Only features every current browser has; `--all-features` writes modules they refuse.
"${WASM_OPT:-wasm-opt}" -O2 --mvp-features --enable-bulk-memory --enable-bulk-memory-opt \
    --enable-sign-ext --enable-mutable-globals --enable-nontrapping-float-to-int \
    --enable-multivalue --enable-reference-types \
    --strip-debug --strip-producers --strip-target-features --memory-packing \
    "$work/trimmed.wasm" -o "$work/engine.wasm"

if [[ -n "${NATIVE:-}" ]]; then
    node "$root/extension/tools/compare-engines.mjs" "$NATIVE" "$work/engine.wasm"
fi

mkdir -p "$output"
install -m 644 "$work/engine.wasm" "$output/safe-paste-engine.wasm"
echo "$output/safe-paste-engine.wasm: $(wc -c <"$output/safe-paste-engine.wasm") bytes," \
    "$(gzip -9 -c "$output/safe-paste-engine.wasm" | wc -c) with gzip"
