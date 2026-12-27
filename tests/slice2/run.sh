#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Reconstruct the two historical peer descriptors and verify the tag bytes.
{ cat tests/slice1/v0.6.9.proto; echo; } > "$tmp/old.proto"
sed '/uint64 entity_id = 6;/d' lib/game_packets.proto > "$tmp/scoped.proto"
(
    cd "$tmp"
    sha256sum -c <<'SUMS'
40508b5be1d09627b0c975c754439f02c70b24189c4a8b858b0af21685c227e9  old.proto
3f30c7dd9da2bf748311ea2242decaf0ebad2a962bbb3377d7dc86d09e99105e  scoped.proto
SUMS
    for seq in 1 2 3 4; do
        shape=old scope=''
        if ((seq > 2)); then shape=scoped scope='room_id:7 session_epoch:9'; fi
        echo "sequence_id:$seq $scope response:{sequence_id:$seq $scope status:'joined' session_token:'fixture'}" |
            protoc --encode=loci2d.ServerPacket "$shape.proto" > "$seq.bin"
    done
)

for ext in proto pb; do
    work=$tmp/$ext
    mkdir -p "$work/lib" "$work/stale"
    cp -r loci loci.lua "$work/"
    cp lib/pb.so lib/protoc.lua "lib/game_packets.$ext" "$work/lib/"
    if [[ $ext == proto ]]; then
        cp "$tmp/old.proto" "$work/stale/game_packets.proto"
    else
        protoc -I"$tmp" --descriptor_set_out="$work/stale/game_packets.pb" old.proto
    fi
    for runtime in lua5.1 luajit; do
        echo "=== $runtime $ext ==="
        (cd "$work" && env -u LUA_INIT -u LUA_PATH -u LUA_CPATH "$runtime" "$root/tests/slice2/contract.lua" "$ext")
    done
done
