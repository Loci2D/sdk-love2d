#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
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
            for pass in 1 2; do
                "$runtime" "$root/tests/slice4/contract.lua" "$ext" | tee "$runtime.$pass"
                cmp "$tmp/proto/lua5.1.1" "$runtime.$pass"
            done
        )
    done
done
