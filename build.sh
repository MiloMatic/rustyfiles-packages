#!/bin/bash
# Builds every package in marketplace/ (a folder with package.json and a Swift package) and
# puts it, zipped, in the local source Settings › Marketplace lists. macos/build.sh runs it to
# put them in the app (Contents/Resources/marketplace), so they come with rustyfiles.
# usage: marketplace/build.sh [source folder]
#   default: $RF_MARKETPLACE_DIR/source, else ~/Library/Application Support/rustyfiles/marketplace/source
set -euo pipefail
cd "$(dirname "$0")"

DEST="${1:-}"
[ -n "$DEST" ] || DEST="${RF_MARKETPLACE_DIR:+$RF_MARKETPLACE_DIR/source}"
[ -n "$DEST" ] || DEST="$HOME/Library/Application Support/rustyfiles/marketplace/source"
mkdir -p "$DEST"
# RF_UNIVERSAL=1 (macos/build.sh for a release): Apple silicon and Intel, as the app
ARCH=()
[ "${RF_UNIVERSAL:-0}" = 1 ] && ARCH=(--arch arm64 --arch x86_64)

for pkg in */; do
    pkg="${pkg%/}"
    [ -f "$pkg/package.json" ] && [ -f "$pkg/Package.swift" ] || continue
    read -r id version < <(python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); print(m["id"], m["version"])' "$pkg/package.json")
    echo "==> $id $version"
    swift build --package-path "$pkg" -c release ${ARCH[@]+"${ARCH[@]}"}
    bin="$(swift build --package-path "$pkg" -c release ${ARCH[@]+"${ARCH[@]}"} --show-bin-path)"
    stage="$(mktemp -d)/$id"
    mkdir -p "$stage"
    cp "$pkg/package.json" "$stage/"
    # every program the manifest names is a product of the Swift package, by its file name
    python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); c=m["contributes"]
print("\n".join(sorted({a["program"] for k in ("contextActions","toolbarFilters","detailSections") for a in c.get(k, [])})))' "$pkg/package.json" |
    while read -r program; do
        mkdir -p "$stage/$(dirname "$program")"
        cp "$bin/$(basename "$program")" "$stage/$program"
    done
    rm -f "$DEST/$id"-*.zip
    ditto -c -k --norsrc --noextattr --keepParent "$stage" "$DEST/$id-$version.zip"
    rm -rf "$(dirname "$stage")"
    echo "$DEST/$id-$version.zip"
done
