#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
output=${1:-$(mktemp -d)}
echo "Directed R-05 artifacts $output"
python3 -B tests/slice5/integrity.py
for ext in proto pb; do
    work=$tmp/$ext
    mkdir -p "$work/lib"
    cp -r loci loci.lua "$work/"
    cp lib/pb.so lib/protoc.lua "lib/game_packets.$ext" "$work/lib/"
    for runtime in lua5.1 luajit; do
        echo "=== $runtime $ext ==="
        (
            cd "$work"
            unset LUA_PATH LUA_CPATH LUA_INIT
            "$runtime" "$root/tests/slice5/contract.lua" "$ext" "$root/examples/slice5"
            python3 -B "$root/tests/slice5/probe.py" "$runtime" "$ext" "$output"
        )
    done
done
