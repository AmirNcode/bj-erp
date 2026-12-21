#!/usr/bin/env bash
# Visibility equivalence gate: does a migration change what any caller can read or write?
# Usage: scripts/rls-perf/equivalence.sh <x_db> <migration.sql>...
# Runs snapshot -> migrations -> snapshot inside one transaction that is always rolled back.
# EQ_SAMPLE=<n> limits callers (self-tests only); the Task 3-4 gates run without it.
# Output: counts and object names only (no uuids / names). Exit 0 on PASS, 1 on FAIL.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
stack="$here/../local-stack.sh"

[ "$#" -ge 2 ] || { echo "usage: $0 <x_db> <migration.sql>..." >&2; exit 2; }
db="$1"; shift
case "$db" in
  x_*) ;;
  *) echo "refusing db '$db': only scratch databases x_* (alter policy locks tables)" >&2; exit 2 ;;
esac
for f in "$@"; do
  [ -f "$f" ] || { echo "no such file: $f" >&2; exit 2; }
  if grep -qiE '^[[:space:]]*(begin|commit|rollback)[[:space:]]*;' "$f"; then
    echo "migration $f contains begin/commit/rollback; not allowed here" >&2; exit 2
  fi
done

sample="${EQ_SAMPLE:-0}"
case "$sample" in ''|*[!0-9]*) echo "EQ_SAMPLE must be a number" >&2; exit 2 ;; esac

ts="$(date +%Y%m%dT%H%M%S)"
# policy-text files live in the main checkout's untracked .bj-deploy
main="$(cd "$here/../.." && git worktree list --porcelain | awk '/^worktree /{print $2; exit}')"
outdir="$main/.bj-deploy/rls-perf"
mkdir -p "$outdir"
textfile="$outdir/policy-text-$ts.txt"
raw="$(mktemp)"
trap 'rm -f "$raw"' EXIT

start=$SECONDS
{
  echo '\set QUIET on'
  echo 'begin;'
  echo "select set_config('rlsperf.sample', '$sample', false);"
  cat "$here/snapshot.sql"
  echo "select pg_temp.snap('before');"
  for f in "$@"; do cat "$f"; echo; done
  echo "select pg_temp.snap('after');"
  cat <<'SQL'
\pset format unaligned
\pset tuples_only on
\echo @@DIFF
select obj || ' | ' || count(*) || ' callers differ'
from (
  select coalesce(b.obj, a.obj) obj
  from (select * from seen where phase = 'before') b
  full join (select * from seen where phase = 'after') a
    on a.uid = b.uid and a.obj = b.obj
  where (b.n, b.h) is distinct from (a.n, a.h)
) d group by obj order by obj;
\echo @@ERRORS
select obj || ' | ' || h || ' | ' || phase || ' | ' || count(*)
from seen where n = -1 group by obj, h, phase order by obj, phase;
\echo @@CHANGED
select policyname || ' on ' || tablename from (
  select coalesce(b.tablename, a.tablename) tablename, coalesce(b.policyname, a.policyname) policyname
  from (select * from ptext where phase = 'before') b
  full join (select * from ptext where phase = 'after') a
    on a.tablename = b.tablename and a.policyname = b.policyname
  where (b.qual, b.with_check) is distinct from (a.qual, a.with_check)) c
order by 1;
\echo @@TEXT
select format(E'### %s.%s [%s]\nqual: %s\ncheck: %s', tablename, policyname, phase, coalesce(qual, '-'), coalesce(with_check, '-'))
from ptext where (tablename, policyname) in (
  select coalesce(b.tablename, a.tablename), coalesce(b.policyname, a.policyname)
  from (select * from ptext where phase = 'before') b
  full join (select * from ptext where phase = 'after') a
    on a.tablename = b.tablename and a.policyname = b.policyname
  where (b.qual, b.with_check) is distinct from (a.qual, a.with_check))
order by tablename, policyname, phase desc;
\echo @@COUNTS
select (select count(distinct uid) from seen where phase = 'before') || ' callers, '
    || (select count(distinct obj) from seen where phase = 'before') || ' objects';
\echo @@END
rollback;
SQL
} | "$stack" psql "$db" > "$raw"

section() { awk -v s="@@$1" '$0==s{on=1;next} /^@@/{on=0} on' "$raw"; }

diffs="$(section DIFF)"
errs="$(section ERRORS)"
changed="$(section CHANGED)"
section TEXT > "$textfile"
k=0; [ -z "$diffs" ] || k=$(printf '%s\n' "$diffs" | wc -l | tr -d ' ')
e=0; [ -z "$errs" ] || e=$(printf '%s\n' "$errs" | wc -l | tr -d ' ')

echo "scope: $(section COUNTS)"
echo "--- objects whose visibility differs (obj | callers) ---"
[ -z "$diffs" ] || printf '%s\n' "$diffs"
echo "--- error cells (obj | sqlstate | phase | callers) ---"
[ -z "$errs" ] || printf '%s\n' "$errs"
echo "--- policies whose text changed ---"
[ -z "$changed" ] || printf '%s\n' "$changed"
echo "(policy before/after text: $textfile)"
echo "run time: $((SECONDS - start)) s"
if [ "$k" -eq 0 ] && [ "$e" -eq 0 ]; then
  echo "EQUIVALENCE PASS"
else
  echo "EQUIVALENCE FAIL ($k objects differ, $e error cells)"
  exit 1
fi
