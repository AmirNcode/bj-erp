#!/usr/bin/env bash
# FR-106: feedback never reaches a database dump, and its clean-up can never hurt a backup.
# Runs liara/backup.sh with its two fixed paths moved into a temporary folder and a fake `docker`.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
W=$(mktemp -d)
fail() { echo "FAIL: $*"; [ ! -f "$W/err" ] || cat "$W/err"; exit 1; }

# 1. Every dump of the database skips both tables.
dumps=$(grep -rnE '^[^#]*pg_dump .*-Fc' "$ROOT/deploy" --include='*.sh' --include=bj-deploy)
[ "$(printf '%s\n' "$dumps" | wc -l | tr -d ' ')" -ge 4 ] || fail "expected at least 4 dumps, found: $dumps"
if missed=$(printf '%s\n' "$dumps" | grep -vF '"${BJ_DUMP_SKIP[@]}"'); then fail "dump without BJ_DUMP_SKIP: $missed"; fi
echo "ok - every dump in deploy/ uses BJ_DUMP_SKIP"

# 2. The daily backup with a fake docker.
mkdir -p "$W/bin" "$W/app/liara" "$W/app/lib" "$W/backups"
cat > "$W/bin/docker" <<'FAKE'
#!/usr/bin/env bash
args="$*"
echo "$args" >> "$W/calls"
case "$args" in
  *pg_dump*) echo dump ;;
  *pg_restore*) cat >/dev/null ;;
  *feedback_gc*)
    ls "$W/backups" > "$W/files-at-gc"
    case "$(cat "$W/gc-mode")" in
      fail) echo "ERROR: function private.feedback_gc() does not exist" >&2; exit 1 ;;
      hang) sleep 60 ;;
      *) echo 0 ;;
    esac ;;
  *) : ;;
esac
FAKE
chmod +x "$W/bin/docker"
cp "$ROOT"/deploy/lib/*.sh "$W/app/lib/"
echo 'POSTGRES_PASSWORD=x' > "$W/app/.env"
: > "$W/app/docker-compose.yml"; : > "$W/app/docker-compose.liara.yml"
echo 'exit 0' > "$W/app/liara/backup-files.sh"
sed -e "s#/opt/bj-erp#$W/app#g" -e "s#/var/backups/bj-erp#$W/backups#g" "$ROOT/deploy/liara/backup.sh" > "$W/app/liara/backup.sh"
export W PATH="$W/bin:$PATH"

backup() {
  echo "$1" > "$W/gc-mode"; : > "$W/calls"; : > "$W/files-at-gc"
  out=$(BJ_FEEDBACK_GC_SECONDS=1 bash "$W/app/liara/backup.sh" 2>"$W/err") || fail "$1: backup exited $?"
  path=$(printf '%s\n' "$out" | tail -1)
  case "$path" in "$W"/backups/daily-*.dump) [ -s "$path" ] || fail "$1: empty dump" ;; *) fail "$1: printed '$path'" ;; esac
}

backup ok
grep pg_dump "$W/calls" | grep -F -- '--exclude-table-data=private.user_feedback ' \
  | grep -qF -- '--exclude-table-data=private.user_feedback_images' || fail "daily dump misses a flag"
echo "ok - the daily dump leaves out both tables"
grep -q feedback_gc "$W/calls" || fail "clean-up not called"
grep -qx "$(basename "$path")" "$W/files-at-gc" || fail "clean-up ran before the dump had its final name"
echo "ok - the clean-up runs after the dump is safe"

backup fail
grep -q 'feedback-gc failed (ignored)' "$W/err" || fail "a failed clean-up is not reported"
echo "ok - a failing clean-up does not fail the backup"

SECONDS=0
backup hang
[ "$SECONDS" -lt 20 ] || fail "a hanging clean-up held the backup for $SECONDS s"
grep -q 'feedback-gc failed (ignored)' "$W/err" || fail "a hanging clean-up is not reported"
echo "ok - a hanging clean-up is stopped"
