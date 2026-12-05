#!/bin/bash
# Builds every package here (a folder with a package.json) and puts it, zipped, in the local
# source Settings › Marketplace lists. A package with a Package.swift is built with SwiftPM; any
# other folder (scripts) is zipped as it is. None of them is part of rustyfiles: the app only
# has the Marketplace, and the user adds the packages.
# usage: ./build.sh [source folder]
#   default: $RF_MARKETPLACE_DIR/source, else ~/Library/Application Support/rustyfiles/marketplace/source
set -euo pipefail
cd "$(dirname "$0")"

DEST="${1:-}"
[ -n "$DEST" ] || DEST="${RF_MARKETPLACE_DIR:+$RF_MARKETPLACE_DIR/source}"
[ -n "$DEST" ] || DEST="$HOME/Library/Application Support/rustyfiles/marketplace/source"
mkdir -p "$DEST"
# RF_UNIVERSAL=1: Apple silicon and Intel, as a release of the app
ARCH=()
[ "${RF_UNIVERSAL:-0}" = 1 ] && ARCH=(--arch arm64 --arch x86_64)

for pkg in */; do
    pkg="${pkg%/}"
    [ -f "$pkg/package.json" ] || continue
    read -r id version < <(python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); print(m["id"], m["version"])' "$pkg/package.json")
    echo "==> $id $version"
    stage="$(mktemp -d)/$id"
    if [ ! -f "$pkg/Package.swift" ]; then
        # a package of scripts (hello-world): nothing to build, the folder is the package
        ditto --norsrc --noextattr "$pkg" "$stage"
    else
        swift build --package-path "$pkg" -c release ${ARCH[@]+"${ARCH[@]}"}
        bin="$(swift build --package-path "$pkg" -c release ${ARCH[@]+"${ARCH[@]}"} --show-bin-path)"
        mkdir -p "$stage"
        cp "$pkg/package.json" "$stage/"
        # every program the manifest names is a product of the Swift package, by its file name
        python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); c=m["contributes"]
print("\n".join(sorted({a["program"] for k in ("contextActions","toolbarFilters","detailSections","panels") for a in c.get(k, [])})))' "$pkg/package.json" |
        while read -r program; do
            mkdir -p "$stage/$(dirname "$program")"
            cp "$bin/$(basename "$program")" "$stage/$program"
            # without debug symbols: they hold the paths of the machine it was built on (the
            # builder's home folder), and the program does not need them. Stripping breaks the
            # signature, so it is signed again (ad hoc, as the linker had done).
            strip -S -x "$stage/$program"
            codesign -f -s - "$stage/$program" 2>/dev/null
        done
    fi
    rm -f "$DEST/$id"-*.zip
    ditto -c -k --norsrc --noextattr --keepParent "$stage" "$DEST/$id-$version.zip"
    rm -rf "$(dirname "$stage")"
    echo "$DEST/$id-$version.zip"
done
