#!/usr/bin/env bash
# The release must unpack as root on the VM: root runs its scripts (backup, feedback export), so no other
# account may own them. The VM keeps the owner written in the tar. Real script, stand-in for docker.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/repo"
cat > "$W/bin/docker" <<'SH'
#!/bin/sh
case "$1" in image) echo amd64 ;; save) echo image ;; esac
SH
chmod +x "$W/bin/docker"
(cd "$ROOT" && git ls-files -z .gitignore deploy supabase | xargs -0 tar -cf -) | tar -xf - -C "$W/repo"
cd "$W/repo"
git init -q
git add -A
git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false commit -qm test
V=$(git rev-parse HEAD)
PATH="$W/bin:$PATH" bash deploy/liara/package-release.sh "$V" > "$W/out" 2>&1 || { cat "$W/out"; echo 'not ok - packaging failed'; exit 1; }
python3 -B - ".bj-deploy/liara/artifacts/$V/release.tar" <<'PY'
import sys, tarfile
members = tarfile.open(sys.argv[1]).getmembers()
names = {m.name.removeprefix('./') for m in members}
for needed in ('stack/liara/feedback-export.sh', 'stack/lib/common.sh', 'stack/RELEASE', 'app-image.tar.gz'):
    assert needed in names, f'not ok - {needed} is missing'
wrong = [(m.name, m.uid, m.gid) for m in members if (m.uid, m.gid) != (0, 0)]
assert not wrong, f'not ok - not owned by root: {wrong[:3]}'
PY
echo 'ok - every file in the release belongs to root'
