#!/usr/bin/env bash
# Hands user feedback to the home server (FR-106). Runs as root through feedback-gate.sh and one exact
# sudo rule:  export  prints one JSON object per line, clear markers first;
#             ack     reads "<uuid> stored|cleared" lines, at most 200, and records them.
# The caller is only trusted to hold the key: its input is matched against a strict pattern before use,
# and it never sees a database error.
set -euo pipefail
umask 077
export LC_ALL=C
MAX_LINES=200
MAX_BYTES=16384
UUID='[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'

refuse() { echo "feedback-export: $2" >&2; exit "$1"; }

case "${1-}:$#" in
  export:1) sql='select private.feedback_export()' ;;
  ack:1 | ack:2) # $2: seconds to wait for the input (tests)
    # Into a file, not a variable: bash would drop zero bytes and empty last lines before they are counted.
    input=$(mktemp); trap 'rm -f "$input"' EXIT
    timeout "${2:-30}" head -c "$((MAX_BYTES + 1))" > "$input" || refuse 65 'input did not end in time'
    size=$(wc -c < "$input")
    [ "$size" -gt 0 ] && [ "$size" -le "$MAX_BYTES" ] || refuse 65 'empty or oversized input'
    [ "$(tr -d '\0' < "$input" | wc -c)" -eq "$size" ] || refuse 65 'malformed line'
    json='' lines=0
    while IFS= read -r line || [ -n "$line" ]; do
      [[ $line =~ ^($UUID)\ (stored|cleared)$ ]] || refuse 65 'malformed line'
      lines=$((lines + 1))
      [ "$lines" -le "$MAX_LINES" ] || refuse 65 'too many lines'
      json+="${json:+,}{\"id\":\"${BASH_REMATCH[1]}\",\"state\":\"${BASH_REMATCH[2]}\"}"
    done < "$input"
    sql="select private.feedback_ack('[$json]'::jsonb)" ;;
  *) refuse 64 'usage: feedback-export.sh export|ack' ;;
esac

cd /opt/bj-erp
. ./lib/common.sh
bj_compose_init "$PWD" liara
set -a; . ./.env; set +a
bj_compose_with_db_password db psql -U supabase_admin -d postgres -qAt -v ON_ERROR_STOP=1 \
  -c "set lock_timeout='10s'; set statement_timeout='60s'; $sql" </dev/null 2>/dev/null \
  || refuse 1 'database call failed'
