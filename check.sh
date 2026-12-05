#!/bin/bash
# Checks the packages here for what CONTRIBUTING.md asks that a script can check: the manifest,
# the programs it names, no web panels, no personal data or secrets, no binaries in the source,
# and (with --zips) that the built zips are universal and not too large. Exits 1 on any problem.
#
# usage: ./check.sh [package folder …]            default: every folder here with a package.json
#        ./check.sh --zips <folder of built zips>   also checks what ./build.sh made
#        RUSTYFILES=<rustyfiles checkout> ./check.sh   also checks the icons against macos/icons.txt
set -euo pipefail
cd "$(dirname "$0")"

ZIPS=""
if [ "${1:-}" = "--zips" ]; then ZIPS="$2"; shift 2; fi
exec python3 -I - "$ZIPS" "${RUSTYFILES:-}" "$@" <<'PY'
import json, os, re, subprocess, sys, tempfile, zipfile

zips, rustyfiles, folders = sys.argv[1], sys.argv[2], sys.argv[3:]
if not folders:
    folders = sorted(d for d in os.listdir(".") if os.path.isfile(os.path.join(d, "package.json")))
problems = []
def bad(where, what): problems.append(f"{where}: {what}")

NAME = re.compile(r"^[a-z0-9_-][a-z0-9._-]*$")
VERSION = re.compile(r"^v?\d+(\.\d+)*$")
PLACES = {"sidebar", "details"}
icons = None
if rustyfiles:
    with open(os.path.join(rustyfiles, "macos", "icons.txt")) as f:
        icons = {l.strip() for l in f if l.strip() and not l.startswith("#")}

# what must never be in a package: an email address, a home folder path, a key
PERSONAL = [
    (re.compile(rb"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"), "an email address"),
    (re.compile(rb"/Users/[A-Za-z][^/\s\"']*"), "a path in someone's home folder"),
    (re.compile(rb"-----BEGIN [A-Z ]*PRIVATE KEY-----"), "a private key"),
    (re.compile(rb"(?i)(api[_-]?key|secret|token)\s*[:=]\s*['\"][A-Za-z0-9_\-]{16,}"), "what looks like a key or token"),
]
# a Mach-O or similar binary file, by its first bytes
BINARY = {b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"}

published = set()
if os.path.isfile("index.json"):
    with open("index.json") as f:
        published = {(e["manifest"].get("id"), e["manifest"].get("version")) for e in json.load(f).get("packages", [])}

def program_exists(pkg, program, swift):
    path = os.path.normpath(os.path.join(pkg, program))
    if os.path.isabs(program) or not path.startswith(pkg + os.sep):
        return "points outside the package"
    if swift:
        # built by ./build.sh from the Swift package: an executable target of that name
        name = os.path.basename(program)
        return None if os.path.isdir(os.path.join(pkg, "Sources", name)) else f"no Sources/{name} to build it from"
    if not os.path.isfile(path): return "is missing"
    if not os.access(path, os.X_OK): return "cannot be run (chmod +x)"
    return None

for pkg in folders:
    pkg = pkg.rstrip("/")
    try:
        with open(os.path.join(pkg, "package.json")) as f: m = json.load(f)
    except Exception as e:
        bad(pkg, f"package.json cannot be read: {e}"); continue
    for key in ("id", "name", "version", "description", "contributes"):
        if not m.get(key): bad(pkg, f"package.json has no {key}")
    if m.get("id") and not NAME.match(m["id"]): bad(pkg, "id may hold only a-z 0-9 . - _")
    if m.get("version") and not VERSION.match(m["version"]): bad(pkg, "version is not numbers with dots")
    # a version not published yet says what it changed (those published before this rule did not)
    if m.get("version") and (m.get("id"), m["version"]) not in published \
            and not any(c.get("version") == m["version"] for c in m.get("changes", [])):
        bad(pkg, f"changes has no notes for version {m.get('version')}")
    c = m.get("contributes") or {}
    if c.get("webPanels"):
        bad(pkg, "has webPanels: web panels are for Local packages only (CONTRIBUTING.md); make a native panel")
    swift = os.path.isfile(os.path.join(pkg, "Package.swift"))
    for kind in ("contextActions", "detailSections", "toolbarFilters", "panels"):
        for item in c.get(kind, []):
            where = f"{pkg}: {kind} {item.get('id', '?')}"
            if not item.get("id"): bad(where, "has no id")
            programs = [item.get("program")] + ([item["report"].get("program")] if isinstance(item.get("report"), dict) else [])
            for p in programs:
                if not p: bad(where, "has no program"); continue
                why = program_exists(pkg, p, swift)
                if why: bad(where, f"program {p} {why}")
            if kind == "panels" and item.get("place") not in PLACES:
                bad(where, "place must be sidebar or details")
            if icons is not None and item.get("icon") and item["icon"] not in icons:
                bad(where, f"icon {item['icon']} is not in rustyfiles' macos/icons.txt")
    # every file: no personal data, no binaries (the source is built by the maintainers)
    for root, dirs, files in os.walk(pkg):
        dirs[:] = [d for d in dirs if d not in (".build", ".swiftpm", ".git")]
        for name in files:
            path = os.path.join(root, name)
            if name == ".DS_Store":
                bad(path, "a Finder file: remove it"); continue
            with open(path, "rb") as f: data = f.read()
            if data[:4] in BINARY:
                bad(path, "a built program: send the source, the maintainers build it"); continue
            for rx, what in PERSONAL:
                hit = rx.search(data)
                if hit: bad(path, f"has {what}: {hit.group(0)[:60].decode(errors='replace')}")

# the index never lists a package with web panels
if os.path.isfile("index.json"):
    with open("index.json") as f:
        for e in json.load(f).get("packages", []):
            if e.get("manifest", {}).get("contributes", {}).get("webPanels"):
                bad("index.json", f"{e['manifest'].get('id')} has webPanels")

# what ./build.sh made: universal programs, and a size that is not wasteful
if zips:
    for name in sorted(os.listdir(zips)):
        if not name.endswith(".zip"): continue
        z = os.path.join(zips, name)
        if os.path.getsize(z) > 20 * 1024 * 1024: bad(z, "is larger than 20 MB")
        with tempfile.TemporaryDirectory() as tmp:
            zipfile.ZipFile(z).extractall(tmp)
            for root, _, files in os.walk(tmp):
                for f in files:
                    path = os.path.join(root, f)
                    with open(path, "rb") as fh: data = fh.read()
                    head = data[:4]
                    # what is published must hold no personal data either: a program built with
                    # debug symbols keeps the builder's paths (build.sh strips them)
                    for rx, what in PERSONAL:
                        hit = rx.search(data)
                        if hit: bad(f"{name}: {os.path.relpath(path, tmp)}", f"has {what}: {hit.group(0)[:60].decode(errors='replace')}")
                    if head in BINARY:
                        archs = subprocess.run(["lipo", "-archs", path], capture_output=True, text=True).stdout.split()
                        if not {"arm64", "x86_64"} <= set(archs):
                            bad(f"{name}: {os.path.relpath(path, tmp)}", f"is {' '.join(archs) or 'not a program'}, not arm64 and x86_64 (RF_UNIVERSAL=1 ./build.sh)")

if problems:
    print("\n".join(problems)); print(f"\n{len(problems)} problem(s)"); sys.exit(1)
print(f"{len(folders)} package(s) checked: no problems")
PY
