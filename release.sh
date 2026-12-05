#!/bin/bash
# Publishes the packages for the Marketplace in rustyfiles: every package whose version is not in
# index.json yet is built for Apple silicon and Intel, its zip is uploaded to a GitHub release
# named <id>-<version>, and its entry is written into index.json: the package.json as it is, the
# zip's URL, SHA-256 and size. rustyfiles reads index.json from the main branch and lists those
# packages as available; it installs a zip only when its SHA-256 is the one listed.
# A version already in index.json is never built or uploaded again (its zip would differ).
# Afterwards, commit and push index.json. Needs gh, signed in with write access to the repository.
# usage: ./release.sh
set -euo pipefail
cd "$(dirname "$0")"
REPO="${RF_PACKAGES_REPO:-MiloMatic/rustyfiles-packages}"
DIST="$(mktemp -d)"
trap 'rm -rf "$DIST"' EXIT

RF_UNIVERSAL=1 ./build.sh "$DIST" >/dev/null
python3 - "$DIST" "$REPO" <<'PY'
import hashlib, json, os, subprocess, sys
dist, repo = sys.argv[1], sys.argv[2]
try:
    index = json.load(open("index.json"))
except FileNotFoundError:
    index = {"packages": []}
old = {e["manifest"]["id"]: e for e in index["packages"]}
entries = []
for pkg in sorted(os.listdir(".")):
    path = os.path.join(pkg, "package.json")
    if not os.path.isfile(path):
        continue
    manifest = json.load(open(path))
    pid, version = manifest["id"], manifest["version"]
    if pid in old and old[pid]["manifest"]["version"] == version:
        entries.append(old[pid])
        continue
    tag = f"{pid}-{version}"
    zip_path = os.path.join(dist, f"{tag}.zip")
    notes = next((c["notes"] for c in manifest.get("changes", []) if c["version"] == version), [])
    subprocess.run(["gh", "release", "create", tag, zip_path, "--repo", repo,
                    "--title", f"{manifest['name']} {version}",
                    "--notes", "\n".join(f"- {n}" for n in notes) or manifest.get("description", "")], check=True)
    data = open(zip_path, "rb").read()
    entries.append({
        "manifest": manifest,
        "url": f"https://github.com/{repo}/releases/download/{tag}/{tag}.zip",
        "sha256": hashlib.sha256(data).hexdigest(),
        "size": len(data),
    })
    print(f"released {tag}")
with open("index.json", "w") as f:
    json.dump({"packages": entries}, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY
echo "index.json is up to date: commit and push it."
