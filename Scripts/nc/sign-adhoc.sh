#!/usr/bin/env bash
# Re-signs a copy of a built IPA, ad-hoc, with zsign compiled for this machine
# then checks every signature with verify_sig.py. It shows
# that zsign replaces the build's own signatures cleanly. zsign signs without
# entitlements here, so this copy can't be installed and must never be shipped.
#
#   NC_ZSIGN_SRC=/path/to/zsign/src bash Scripts/nc/sign-adhoc.sh build/nc/LiveContainer.ipa
#
# NC_ZSIGN_SRC: zsign's src/ folder (https://github.com/zhlynn/zsign, commit
#   614caa8d or compatible). Needs a host C++ compiler, OpenSSL and zlib headers.
# NC_ZSIGN_BUILD: where the host zsign-adhoc command is built (default
#   build/nc/tools). It is rebuilt when missing or older than its sources.
# The signed copy goes to build/nc/adhoc/<ipa name>/Payload.
set -euo pipefail
NC_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NC_REPO="$(cd "$NC_SCRIPTS/../.." && pwd)"
: "${NC_BUILD_DIR:=$NC_REPO/build/nc}"
: "${NC_ZSIGN_BUILD:=$NC_BUILD_DIR/tools}"
: "${HOST_CC:=cc}"
: "${HOST_CXX:=c++}"
die() { echo "error: $*" >&2; exit 1; }

[[ $# == 1 && -f "$1" ]] || die "usage: $0 <path to .ipa>"
IPA="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
TOOL="$NC_ZSIGN_BUILD/zsign-adhoc"

if [[ -n "${NC_ZSIGN_SRC:-}" ]]; then
    [[ -f "$NC_ZSIGN_SRC/bundle.cpp" && -d "$NC_ZSIGN_SRC/common" ]] ||
        die "NC_ZSIGN_SRC=$NC_ZSIGN_SRC is not zsign's src/ folder"
    if [[ ! -x "$TOOL" ]] || [[ -n "$(find "$NC_ZSIGN_SRC" "$NC_SCRIPTS/tools/zsign-adhoc.cpp" -newer "$TOOL" -type f | head -n 1)" ]]; then
        echo "Building $TOOL from $NC_ZSIGN_SRC"
        mkdir -p "$NC_ZSIGN_BUILD/obj"
        objects=()
        for src in "$NC_ZSIGN_SRC"/third-party/minizip/*.c; do
            obj="$NC_ZSIGN_BUILD/obj/$(basename "$src").o"
            "$HOST_CC" -O1 -w -c "$src" -o "$obj"
            objects+=("$obj")
        done
        "$HOST_CXX" -std=c++17 -O1 -w -I "$NC_ZSIGN_SRC" -I "$NC_ZSIGN_SRC/common" \
            "$NC_ZSIGN_SRC"/*.cpp "$NC_ZSIGN_SRC"/common/*.cpp "$NC_SCRIPTS/tools/zsign-adhoc.cpp" \
            "${objects[@]}" -lcrypto -lz -o "$TOOL"
    fi
fi
[[ -x "$TOOL" ]] || die "no $TOOL yet; set NC_ZSIGN_SRC to zsign's src/ folder to build it"

OUT="$NC_BUILD_DIR/adhoc/$(basename "$IPA" .ipa)"
rm -rf "$OUT"
mkdir -p "$OUT"
(cd "$OUT" && unzip -q "$IPA")
"$TOOL" "$OUT" > "$OUT.log" 2>&1 || { cat "$OUT.log" >&2; die "zsign failed (log: $OUT.log)"; }
echo "Ad-hoc signed a copy in $OUT/Payload"
python3 "$NC_SCRIPTS/verify_sig.py" "$OUT/Payload"
