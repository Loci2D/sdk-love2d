#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for ext in proto pb; do
    work=$tmp/$ext
    mkdir -p "$work/lib"
    cp -r loci loci.lua loci_client.lua test_sdk.lua "$work/"
    cp lib/network_stats.lua lib/pb.so lib/protoc.lua "lib/game_packets.$ext" "$work/lib/"
    for runtime in lua5.1 luajit; do
        echo "=== $runtime $ext ==="
        (
            cd "$work"
            unset LUA_PATH LUA_CPATH LUA_INIT
            "$runtime" -e 'math.random=function() error("global RNG") end; math.randomseed=math.random' test_sdk.lua
            for pass in 1 2; do
                "$runtime" "$root/tests/slice3/contract.lua" "$ext" | tee "$runtime.$pass"
                cmp "$tmp/proto/lua5.1.1" "$runtime.$pass"
            done
        )
    done
done
