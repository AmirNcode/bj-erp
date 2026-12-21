#!/usr/bin/env bash
# Negative self-tests for equivalence.sh: each deliberately wrong change must make it FAIL.
# Usage: scripts/rls-perf/selftest.sh <x_db>      (about 4 min, EQ_SAMPLE=20)
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
db="${1:?usage: $0 <x_db>}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

# (a) write policy loses its has_perm arm: must differ on its :using object
cat > "$tmp/a.sql" <<'SQL'
alter policy holidays_update_editor on public.holidays
  using (company_id = (select p.company_id from public.profiles p where p.id = (select auth.uid())))
  with check (company_id = (select p.company_id from public.profiles p where p.id = (select auth.uid())));
SQL
# (b) approval queue returns nothing: must differ on the queue object
cat > "$tmp/b.sql" <<'SQL'
create or replace function public.app_approval_queue(p_status public.leave_status default 'pending'::public.leave_status)
  returns jsonb language sql as $$ select '[]'::jsonb $$;
SQL

fail=0
check() { # name file expected-object
  out="$(EQ_SAMPLE=20 "$here/equivalence.sh" "$db" "$2" 2>&1)"
  if echo "$out" | grep -q 'EQUIVALENCE FAIL' && echo "$out" | grep -qF "$3"; then
    echo "ok   $1 (failed on $3)"
  else
    echo "BAD  $1: tool did not flag $3"; fail=1
  fi
}
check "write policy without has_perm" "$tmp/a.sql" 'policy holidays.holidays_update_editor:using'
check "queue returning []" "$tmp/b.sql" 'fn:app_approval_queue(pending)'
exit $fail
