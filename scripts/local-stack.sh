#!/usr/bin/env bash
# Drive the owner's local test stack on :3501 (Compose project bj-approvals-finance,
# private state in <main checkout>/.bj-deploy/approvals-finance). One command per step that
# agents used to hand-type: point the stack at a worktree, dump the DB, apply migrations
# through the ledger, rebuild the app, dry-run SQL on a throwaway clone, run psql.
#
# Output is kept short on purpose (one summary line per step); full output goes to
# .bj-deploy/approvals-finance/logs/. Works from the main checkout or any worktree.
# macOS Bash 3.2 compatible (deploy/lib rule): no associative arrays, no mapfile.
set -uo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/local-stack.sh <command> [args]

  status                  what :3501 runs, health, SMS/cron safety, newest ledger rows, disk
  use <worktree|main>     point :3501 at a worktree (no rebuild); warns if the DB holds
                          migrations that worktree lacks
  dump <label>            pg_dump db postgres -> pre-<label>-<ts>.dump, keep the newest 5
  migrate <label>         apply the active worktree's pending migrations via the ledger
                          (release <label>-local), sync the View as hook, restart rest
  build                   rebuild + restart the app from the active worktree, wait for health
  deploy <label>          dump + migrate + build (the usual "update :3501" step)
  clone <name>            fresh throwaway DB x_<name> copied from db postgres
  drop <name>             drop throwaway DB x_<name>
  sqltest <db> <file>...  run SQL files in order against <db> (e.g. x_fr99); one line per file:
                          PASS count, or the first ERROR. Stops at the first failing file.
  psql [db] [psql args]   psql as supabase_admin in the db container (default db postgres);
                          stdin passes through: scripts/local-stack.sh psql x_fr99 < q.sql
  prune [--dry-run]       docker builder prune + dump rotation (keep newest 5)

Env overrides: BJ_STACK_DIR, BJ_STACK_PROJECT, BJ_STACK_PORT, BJ_KEEP_DUMPS.
EOF
}

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
MAIN=$(cd "$(git -C "$here" rev-parse --path-format=absolute --git-common-dir)/.." && pwd)
STACK=${BJ_STACK_DIR:-$MAIN/.bj-deploy/approvals-finance}
PROJECT=${BJ_STACK_PROJECT:-bj-approvals-finance}
PORT=${BJ_STACK_PORT:-3501}
KEEP=${BJ_KEEP_DUMPS:-5}
DB="$PROJECT-db-1"
REST="$PROJECT-rest-1"
LOGS="$STACK/logs"
ACTIVE_FILE="$STACK/active-worktree"
TS=$(date +%Y%m%d-%H%M%S)

say()  { printf '%s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[ -f "$STACK/.env" ] || die "no $STACK/.env — the :3501 stack is not set up on this machine"
mkdir -p "$LOGS"

pg() { docker exec -i "$DB" psql -U supabase_admin -v ON_ERROR_STOP=1 "$@"; }
# deploy/lib/migrations.sh expects pgexec(): psql as supabase_admin on db postgres.
pgexec() { pg -d postgres "$@"; }

valid_name() {
  case "${1:-}" in ''|*[!A-Za-z0-9._-]*) die "invalid $2 '${1:-}' (letters, digits, . _ - only)" ;; esac
}

db_running() { [ "$(docker inspect -f '{{.State.Running}}' "$DB" 2>/dev/null)" = true ]; }
need_db() { db_running || die "container $DB is not running (start the stack: scripts/local-stack.sh build)"; }

active_worktree() {
  if [ -f "$ACTIVE_FILE" ]; then cat "$ACTIVE_FILE"; else printf '%s\n' "$MAIN"; fi
}

# Compose override = the stack's compose.yml with the app build context swapped to the worktree.
write_override() {
  local wt="$1"
  # sed pattern + replacement: refuse paths that could break or inject into the expression.
  case "$wt$MAIN" in *[!A-Za-z0-9._/-]*) die "unsupported characters in path $wt (letters, digits, . _ - / only)" ;; esac
  [ -f "$STACK/compose.yml" ] || die "missing $STACK/compose.yml"
  sed "s#context: $MAIN\$#context: $wt#" "$STACK/compose.yml" > "$STACK/compose-active.yml"
  grep -q "context: $wt\$" "$STACK/compose-active.yml" || die "could not set the build context in compose-active.yml"
}

compose() {
  local wt; wt=$(active_worktree)
  # Regenerate every time so a later edit of compose.yml (ports, volumes) is never lost.
  write_override "$wt"
  (cd "$wt" && docker compose -p "$PROJECT" --env-file "$STACK/.env" \
    -f deploy/docker-compose.yml -f "$STACK/compose-active.yml" "$@")
}

health() {
  local tries="${1:-12}" i=0 code
  while [ "$i" -lt "$tries" ]; do
    i=$((i + 1))
    code=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:$PORT/api/health" || true)
    [ "$code" = 200 ] && { printf '200'; return 0; }
    [ "$i" -lt "$tries" ] && sleep 5
  done
  printf '%s' "${code:-none}"; return 1
}

disk_pct() { docker exec "$DB" df -P / 2>/dev/null | awk 'NR==2 {gsub("%","",$5); print $5}'; }

rotate_dumps() {
  local dry="${1:-}" n=0 f
  for f in $(ls -t "$STACK"/pre-*.dump 2>/dev/null); do
    n=$((n + 1))
    [ "$n" -le "$KEEP" ] && continue
    if [ "$dry" = --dry-run ]; then say "would delete $(basename "$f")"; else rm -f "$f" && say "deleted old dump $(basename "$f")"; fi
  done
}

safety_line() {
  local sms cron
  sms=$(pgexec -tAc "select coalesce(mode::text,'?') || case when api_key is null then '' else ' (KEY SET)' end from private.sms_settings limit 1" 2>/dev/null | tr -d '\r')
  cron=$(pgexec -tAc "select count(*) from cron.job where active" 2>/dev/null | tr -d '[:space:]')
  say "safety:   sms=${sms:-?}  active cron jobs=${cron:-?}"
  if [ "${sms%% *}" != off ] || [ "${cron:-1}" != 0 ]; then
    warn "SMS is not off or cron jobs are active — the local DB holds real phone numbers. Fix before testing:"
    warn "  scripts/local-stack.sh psql -c \"update private.sms_settings set mode='off', api_key=null, username=null\" -c \"update cron.job set active=false\""
  fi
}

cmd_status() {
  local wt branch app_created
  wt=$(active_worktree)
  branch=$(git -C "$wt" rev-parse --abbrev-ref HEAD 2>/dev/null || echo '?')
  say "worktree: $wt ($branch @ $(git -C "$wt" rev-parse --short HEAD 2>/dev/null))"
  app_created=$(docker inspect -f '{{.Created}}' "$PROJECT-app-1" 2>/dev/null | cut -c1-16)
  say "app:      ${app_created:-not running}   health: $(health 1 || true)"
  need_db
  safety_line
  say "ledger (newest 3):"
  pgexec -tAc "select '  ' || filename || '  ' || release_version || '  ' || to_char(applied_at,'YYYY-MM-DD HH24:MI') from bj_deploy.schema_migrations order by filename desc limit 3"
  say "clones:   $(pgexec -tAc "select coalesce(string_agg(datname, ' '), 'none') from pg_database where datname like 'x\_%'")"
  say "dumps:    $(ls "$STACK"/pre-*.dump 2>/dev/null | wc -l | tr -d ' ') kept (max $KEEP)   disk: $(disk_pct)% used"
}

cmd_use() {
  local target="${1:-}" wt missing
  [ -n "$target" ] || die "usage: use <worktree path|main>"
  if [ "$target" = main ]; then wt=$MAIN; else wt=$(cd "$target" 2>/dev/null && pwd) || die "no such directory: $target"; fi
  [ -d "$wt/supabase/migrations" ] || die "$wt is not a bj checkout"
  write_override "$wt"
  printf '%s\n' "$wt" > "$ACTIVE_FILE"
  say ":$PORT now builds from $wt ($(git -C "$wt" rev-parse --abbrev-ref HEAD)); run 'build' or 'deploy <label>' to apply"
  if db_running; then
    missing=$(pgexec -tAc "select filename from bj_deploy.schema_migrations order by 1" | while read -r f; do
      [ -n "$f" ] && [ ! -f "$wt/supabase/migrations/$f" ] && printf '%s ' "$f"; done)
    if [ -n "$missing" ]; then
      warn "the DB holds migrations this worktree lacks: $missing"
      warn "its app may not match the schema; restore the matching pre-*.dump first if that matters"
    fi
  fi
  [ -f "$wt/.env.local" ] || warn "$wt has no .env.local (npm run build in the worktree needs it: cp $MAIN/.env.local $wt/)"
}

cmd_dump() {
  local label="${1:-}" out
  valid_name "$label" label; need_db
  out="$STACK/pre-$label-$TS.dump"
  docker exec "$DB" pg_dump -U supabase_admin -Fc -d postgres > "$out" || { rm -f "$out"; die "pg_dump failed"; }
  [ -s "$out" ] || { rm -f "$out"; die "pg_dump wrote an empty file"; }
  say "dump:     $(basename "$out") ($(du -h "$out" | cut -f1 | tr -d ' '))"
  rotate_dumps
}

cmd_migrate() {
  local label="${1:-}" wt log
  valid_name "$label" label; need_db
  wt=$(active_worktree); log="$LOGS/migrate-$label-$TS.log"
  # shellcheck source=/dev/null
  . "$wt/deploy/lib/common.sh"; . "$wt/deploy/lib/migrations.sh"
  if ! bj_apply_migrations "$wt/supabase/migrations" "$label-local" > "$log" 2>&1; then
    tail -5 "$log" >&2; die "migrations failed (full log: $log)"
  fi
  local applied; applied=$(grep -c '^  apply ' "$log" || true)
  grep '^  apply ' "$log" | sed 's/^  apply /applied:  /'
  docker restart "$REST" >/dev/null || die "could not restart $REST"
  say "migrate:  $applied applied, rest restarted (log: $log)"
}

cmd_build() {
  local wt log code
  wt=$(active_worktree); log="$LOGS/build-$TS.log"
  say "build:    $(git -C "$wt" rev-parse --abbrev-ref HEAD) @ $(git -C "$wt" rev-parse --short HEAD) ..."
  if ! compose up -d --build app > "$log" 2>&1; then tail -8 "$log" >&2; die "build failed (full log: $log)"; fi
  code=$(health) || { tail -5 "$log" >&2; die "app not healthy after build (health $code; log: $log)"; }
  say "build:    done, health $code (log: $log)"
  local pct; pct=$(disk_pct)
  if [ -n "$pct" ] && [ "$pct" -ge 80 ]; then
    docker builder prune -f > "$LOGS/prune-$TS.log" 2>&1 && say "prune:    disk was $pct%, builder cache cleared (now $(disk_pct)%)"
  fi
}

cmd_deploy() {
  local label="${1:-}"
  valid_name "$label" label; need_db
  cmd_dump "$label"
  cmd_migrate "$label"
  cmd_build
  safety_line
  say "deploy:   http://127.0.0.1:$PORT is up on $(git -C "$(active_worktree)" rev-parse --abbrev-ref HEAD); sign in at APP_ORIGIN ($(grep '^APP_ORIGIN=' "$STACK/.env" | cut -d= -f2-))"
}

cmd_clone() {
  local name="${1:-}" errs
  valid_name "$name" name; need_db
  pgexec -qc "set client_min_messages = warning" -c "drop database if exists \"x_$name\"" -c "create database \"x_$name\"" >/dev/null || die "could not create x_$name"
  errs=$(docker exec "$DB" sh -c "pg_dump -U supabase_admin -Fc -d postgres | pg_restore -U supabase_admin -d x_$name --no-owner 2>&1 | grep -c '^pg_restore: error'" || true)
  # The container shell has no pipefail: a failed pg_dump would still look "ready". Check the copy.
  [ "$(pg -d "x_$name" -tAc "select to_regclass('public.profiles') is not null" 2>/dev/null | tr -d '[:space:]')" = t ] \
    || die "x_$name is empty or incomplete after restore (pg_dump/pg_restore failed; drop it: scripts/local-stack.sh drop $name)"
  say "clone:    x_$name ready (${errs:-0} restore errors; a few pg_cron/graphql ones are expected)"
}

cmd_drop() {
  local name="${1:-}"
  valid_name "$name" name; need_db
  pgexec -qc "drop database if exists \"x_$name\"" >/dev/null && say "drop:     x_$name gone"
}

cmd_sqltest() {
  local db="${1:-}" f out rc passes first
  valid_name "$db" db; shift || true
  [ "$#" -gt 0 ] || die "usage: sqltest <db> <file>..."
  [ "$db" != postgres ] || die "refusing to run SQL files on db postgres — clone first (applying a migration freezes it)"
  need_db
  for f in "$@"; do
    [ -f "$f" ] || die "no such file: $f"
    out=$(pg -d "$db" -q < "$f" 2>&1); rc=$?
    printf '%s\n' "$out" > "$LOGS/sqltest-$(basename "$f" .sql)-$TS.log"
    passes=$(printf '%s\n' "$out" | grep -c 'PASS' || true)
    first=$(printf '%s\n' "$out" | grep -m1 -E 'ERROR|FAIL' || true)
    if [ "$rc" -ne 0 ] || [ -n "$first" ]; then
      say "FAIL $(basename "$f"): $passes pass, then: ${first:-exit $rc}"
      say "     full output: $LOGS/sqltest-$(basename "$f" .sql)-$TS.log"
      return 1
    fi
    say "ok   $(basename "$f"): $passes pass"
  done
}

cmd_psql() {
  local db=postgres
  case "${1:-}" in ''|-*) ;; *) db=$1; shift ;; esac
  need_db
  pg -d "$db" "$@"
}

cmd_prune() {
  if [ "${1:-}" = --dry-run ]; then
    rotate_dumps --dry-run; docker builder du 2>/dev/null | tail -1; return 0
  fi
  local before; before=$(disk_pct)
  docker builder prune -f > "$LOGS/prune-$TS.log" 2>&1 || warn "builder prune failed"
  rotate_dumps
  say "prune:    disk $before% -> $(disk_pct)%"
}

cmd=${1:-}; shift || true
case "$cmd" in
  status)  cmd_status ;;
  use)     cmd_use "$@" ;;
  dump)    cmd_dump "$@" ;;
  migrate) cmd_migrate "$@" ;;
  build)   cmd_build ;;
  deploy)  cmd_deploy "$@" ;;
  clone)   cmd_clone "$@" ;;
  drop)    cmd_drop "$@" ;;
  sqltest) cmd_sqltest "$@" ;;
  psql)    cmd_psql "$@" ;;
  prune)   cmd_prune "$@" ;;
  ''|-h|--help|help) usage ;;
  *) usage >&2; exit 2 ;;
esac
