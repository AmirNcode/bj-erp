#!/usr/bin/env bash
# FR-106: what the home server's SSH key can do on the Liara VM. Fake `sudo` and `docker`; no database.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
GATE="$ROOT/deploy/liara/feedback-gate.sh"
W=$(mktemp -d)
fail() { echo "FAIL: $*"; [ ! -s "$W/err" ] || cat "$W/err"; exit 1; }
mkdir -p "$W/bin" "$W/app/liara" "$W/app/lib"
export W

# ── The gate ────────────────────────────────────────────────────────────────
printf '#!/usr/bin/env bash\nprintf "%%s|" "$@" >> "$W/sudo"; echo >> "$W/sudo"\n' > "$W/bin/sudo"
chmod +x "$W/bin/sudo"
gate() { : > "$W/sudo"; rc=0; SSH_ORIGINAL_COMMAND="$1" sh "$GATE" "$W/bin/sudo" >"$W/out" 2>"$W/err" || rc=$?; }

for word in export ack; do
  gate "$word"
  [ "$rc" = 0 ] || fail "gate refused '$word' ($rc)"
  [ "$(cat "$W/sudo")" = "-n|/usr/bin/bash|/opt/bj-erp/liara/feedback-export.sh|$word|" ] || fail "gate ran: $(cat "$W/sudo")"
done
echo "ok - the gate runs exactly the two commands"

for bad in "" "export; id" "export x" "bash" " export" "EXPORT" "ack
id" '$(id)' "*"; do
  gate "$bad"
  [ "$rc" = 64 ] || fail "gate answered $rc to '$bad'"
  [ ! -s "$W/sudo" ] || fail "gate called sudo for '$bad'"
done
rc=0; env -u SSH_ORIGINAL_COMMAND sh "$GATE" "$W/bin/sudo" >/dev/null 2>&1 || rc=$?
[ "$rc" = 64 ] || fail "gate without a command answered $rc"
grep -q '/usr/bin/sudo' "$GATE" || fail "the gate must name sudo by its full path"
echo "ok - the gate refuses everything else without calling sudo"

# ── The script ──────────────────────────────────────────────────────────────
cat > "$W/bin/docker" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$W/calls"
if [ -e "$W/db-down" ]; then echo 'ERROR: SECRET TEXT' >&2; exit 1; fi
case "$*" in
  *feedback_export*) printf '{"type":"cleared"}\n{"type":"item"}\n' ;;
  *feedback_ack*) echo 2 ;;
esac
FAKE
chmod +x "$W/bin/docker"
cp "$ROOT"/deploy/lib/*.sh "$W/app/lib/"
echo 'POSTGRES_PASSWORD=x' > "$W/app/.env"
: > "$W/app/docker-compose.yml"; : > "$W/app/docker-compose.liara.yml"
sed "s#/opt/bj-erp#$W/app#g" "$ROOT/deploy/liara/feedback-export.sh" > "$W/app/liara/feedback-export.sh"
export PATH="$W/bin:$PATH"
run() { : > "$W/calls"; rc=0; bash "$W/app/liara/feedback-export.sh" "$@" >"$W/out" 2>"$W/err" || rc=$?; }
A=1a2b3c4d-0000-4000-8000-000000000001
B=1a2b3c4d-0000-4000-8000-00000000000F

run export </dev/null
[ "$rc" = 0 ] || fail "export exited $rc"
[ "$(cat "$W/out")" = '{"type":"cleared"}
{"type":"item"}' ] || fail "export printed: $(cat "$W/out")"
grep -q "statement_timeout='60s'" "$W/calls" || fail "no statement timeout"
echo "ok - export prints the database lines and nothing else"

run ack < <(printf '%s stored\n%s cleared\n' "$A" "$B")
[ "$rc" = 0 ] || fail "ack exited $rc"
grep -qF "private.feedback_ack('[{\"id\":\"$A\",\"state\":\"stored\"},{\"id\":\"$B\",\"state\":\"cleared\"}]'" "$W/calls" \
  || fail "ack called: $(cat "$W/calls")"
run ack < <(for _ in $(seq 200); do echo "$A stored"; done)
[ "$rc" = 0 ] || fail "200 lines: $rc"
echo "ok - ack passes ids and states on"

refused() {
  [ "$rc" = 65 ] || fail "$1: exited $rc"
  [ ! -s "$W/calls" ] || fail "$1: reached the database"
}
run ack < <(printf '%s stored\nx\n' "$A");                       refused "malformed line"
run ack < <(printf "%s stored'); drop table x; --\n" "$A");      refused "SQL in a line"
run ack < <(printf '%s deleted\n' "$A");                         refused "unknown state"
run ack < <(printf '%s stored\n\n%s stored\n' "$A" "$A");        refused "empty line"
run ack < <(for _ in $(seq 201); do echo "$A stored"; done);     refused "201 lines"
run ack < <(head -c 20000 /dev/zero | tr '\0' 'a');              refused "more than 16 KB"
run ack < <(echo "$A stored"; head -c 20000 /dev/zero | tr '\0' '\n'); refused "more than 16 KB, padded with empty lines"
run ack < <(printf '%s sto\0red\n' "$A");                           refused "a zero byte"
run ack < <(yes | tr -d '\n');                                   refused "one endless line"
run ack < /dev/null;                                             refused "empty input"
SECONDS=0
run ack 1 < <(echo "$A stored"; sleep 15);                       refused "input that never ends"
[ "$SECONDS" -lt 10 ] || fail "waited $SECONDS s for input"
echo "ok - ack refuses bad input before the database"

for args in "" "bash" "export x y"; do
  # shellcheck disable=SC2086
  run $args </dev/null
  [ "$rc" = 64 ] || fail "script answered $rc to '$args'"
done
: > "$W/db-down"
run export </dev/null
[ "$rc" = 1 ] || fail "database error: exited $rc"
if grep -q SECRET "$W/out" "$W/err"; then fail "database error text was printed"; fi
echo "ok - database errors stay out of the answer"
