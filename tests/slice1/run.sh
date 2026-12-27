#!/usr/bin/env bash
# Development CI contract. Run from a Linux checkout with the native lib/pb.so.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
qa=$root/tests/slice1
inside=$(mktemp -d "$root/.slice1.XXXXXXXX")
outside=$(mktemp -d /tmp/loci-slice1.XXXXXXXX)
trap 'rm -rf "$inside" "$outside"' EXIT
[[ "$outside/" != "$root/"* ]]
test -s lib/pb.so
protoc --version
# loci2d v0.7.1 (4f7a1c30a341370bb951cde688445832c834c2ae)
echo '74f370af4d68b337efad368d2f36e0d7c64d7e746cc1b51dfb363d7be6376ebb  lib/game_packets.proto' | sha256sum -c -
protoc -Ilib --include_imports --descriptor_set_out="$outside/check.pb" game_packets.proto
cmp lib/game_packets.pb "$outside/check.pb"
sha256sum lib/game_packets.{proto,pb} lib/pb.so

# Linux distribution contents from release.yml. Tests and fixtures stay outside.
files=(loci_client.lua loci.lua loci README.md LICENSE AI_REFERENCE.md lib/game_packets.proto
       lib/game_packets.pb lib/protoc.lua lib/network_stats.lua lib/src lib/pb.so)
mkdir -p "$inside/package/loci2d"
cp -R --parents "${files[@]}" "$inside/package/loci2d/"
tar -C "$inside/package" -czf "$outside/sdk.tar.gz" loci2d
sha256sum "$outside/sdk.tar.gz"

# Deliberately bad local descriptors, generated independently for both formats.
fixtures=$outside/fixtures
mkdir -p "$fixtures/stale" "$fixtures/broken"
cp "$qa/v0.6.9.proto" "$fixtures/stale/game_packets.proto"
make_fixture() {
    mkdir "$fixtures/$1"
    sed "$2" lib/game_packets.proto > "$fixtures/$1/game_packets.proto"
    if cmp -s lib/game_packets.proto "$fixtures/$1/game_packets.proto"; then exit 1; fi
}
make_fixture number 's/ack_movement_sequence_id = 4/ack_movement_sequence_id = 14/'
make_fixture name 's/ack_movement_sequence_id/other_ack/'
make_fixture type 's/uint64 ack_movement/int64 ack_movement/'
make_fixture cardinality 's/uint64 ack_movement/repeated uint64 ack_movement/'
make_fixture identity 's/uint64 entity_id = 6/uint32 entity_id = 6/'
make_fixture payload 's/oneof payload/oneof changed/'
make_fixture intent 's/oneof intent/oneof changed/'
make_fixture fragment 's/bytes payload/string payload/'
make_fixture pong 's/uint64 server_tick/uint32 server_tick/'
make_fixture recovery 's/repeated uint32 missing_chunks/uint32 missing_chunks/'
make_fixture enum 's/PROJECTILE = 3;/PROJECTILE = 3; EXTRA_ENUM = 4;/'
for file in "$fixtures"/*/game_packets.proto; do
    protoc -I"$(dirname "$file")" --descriptor_set_out="${file%.proto}.pb" "$file"
done
printf 'syntax =' > "$fixtures/broken/game_packets.proto"
printf '\x0a\x80' > "$fixtures/broken/game_packets.pb"
printf 'syntax="proto3"; message Other { uint64 id=1; }' > "$fixtures/other.proto"
protoc -I"$fixtures" --descriptor_set_out="$fixtures/other.pb" other.proto

for location in checkout extracted; do
    for ext in proto pb; do
        if [[ $location == checkout ]]; then
            work=$inside/$ext
            mkdir -p "$work/loci2d"
            cp -R --parents "${files[@]}" "$work/loci2d/"
        else
            work=$outside/$ext
            mkdir "$work"
            tar -C "$work" -xzf "$outside/sdk.tar.gz"
            diff -qr "$inside/package/loci2d" "$work/loci2d"
        fi
        sdk=$work/loci2d
        if [[ $ext == proto ]]; then other=pb; else other=proto; fi
        rm "$sdk/lib/game_packets.$other"
        cmp "lib/game_packets.$ext" "$sdk/lib/game_packets.$ext"
        cmp lib/pb.so "$sdk/lib/pb.so"
        for runtime in lua5.1 luajit; do
            echo "=== $location $runtime $ext ==="
            "$runtime" -v
            # No inherited Lua search paths, startup script or checkout modules.
            (cd "$work" && env -u LUA_PATH -u LUA_CPATH -u LUA_INIT "$runtime" \
                "$qa/probe.lua" "$sdk" "$runtime" "$ext" "$fixtures")
        done
    done
done

# Separate decoy controls keep the single-descriptor probes above isolated.
mkdir "$outside/decoy"
cp "$fixtures/stale/game_packets.proto" "$outside/decoy/"
for runtime in lua5.1 luajit; do
    (cd "$outside/decoy" && env -u LUA_INIT LUA_PATH="$outside/pb/?.lua;;" \
        LUA_CPATH="$outside/pb/loci2d/lib/?.so;;" "$runtime" -e '
        local schema = require("loci2d.loci.network.schema")
        local ok, codec = schema.load()
        assert(ok and codec.path:match("/loci2d/lib/game_packets%.pb$"))
        assert(not schema.load(".") and schema.get_pb() == codec)
        print("PASS foreign stale text ignored, explicit stale path rejected")')
done
echo "PASS Slice 1: 8 isolated runtime/descriptor/package combinations"
