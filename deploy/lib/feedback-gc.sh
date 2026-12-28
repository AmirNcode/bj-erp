#!/usr/bin/env bash
# User feedback clean-up (FR-106; runs from liara/backup.sh, best effort): private.feedback_gc() empties
# items that the admin cleared 7 days ago and the home server never fetched.
# Needs bj_compose_init done and POSTGRES_PASSWORD exported (backup.sh does both).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

emptied=$(bj_compose_with_db_password db psql -U supabase_admin -d postgres -qAt -v ON_ERROR_STOP=1 \
  -c "set lock_timeout='5s'; set statement_timeout='60s'; select private.feedback_gc()")
printf 'feedback-gc: old cleared items emptied: %s\n' "$emptied" >&2
