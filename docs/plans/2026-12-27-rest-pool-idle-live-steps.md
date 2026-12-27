# Live steps: keep PostgREST's database connections open (`PGRST_DB_POOL_MAX_IDLETIME`)

**Status:** steps 1–4 done on 2026-12-27 (applied 23:21 UTC); 5 (measure) open. Each step on Liara needs the owner's OK. Move to `docs/archive/` when done.
**Why by hand:** a release refuses a changed `docker-compose.yml` ("Infrastructure changed") until the
server's copy is the same, and it recreates only the `app` container.
**Effect:** `rest` is recreated once; data requests fail for a few seconds. The database, sign-in,
app and gateway containers keep running. No migration, no data change.
**When:** outside working hours in Iran, with no release running. Run from the branch's worktree
(or from `main` once merged).

## 1. Copy the new file to the server (changes nothing yet)

```bash
ssh liara-bj-vm 'sudo -n sh -c "umask 077; cat > /root/compose-rest-pool.yml"' < deploy/docker-compose.yml
```

## 2. Apply

Stops without changing anything if a release is running or if the setting is not the only difference.
If `rest` does not answer within 30 s it puts the old file back by itself.

```bash
ssh liara-bj-vm 'sudo -n bash -s' <<'APPLY'
main() {
  set -euo pipefail
  ROOT=${ROOT:-/opt/bj-erp} PROJECT=${PROJECT:-bj-erp} NEW=${NEW:-/root/compose-rest-pool.yml}
  APP=${APP:-$PROJECT-app-1} LOCK=${LOCK:-/run/lock/bj-liara-release.lock}
  exec 8>"$LOCK"; flock -n 8 || { echo 'A release is running; nothing changed'; exit 1; }
  cd "$ROOT"
  OLD="$ROOT/backups/compose-before-rest-pool.yml"
  dc() { docker compose --project-name "$PROJECT" --project-directory "$ROOT" -f docker-compose.yml -f docker-compose.liara.yml "$@"; }
  ready() {
    for _ in $(seq 15); do
      docker exec "$APP" node -e "fetch('http://rest:3000/holidays?select=holiday_date&limit=1').then(r=>process.exit(r.ok?0:1),()=>process.exit(1))" && return 0
      sleep 2
    done
    return 1
  }
  changed=$(diff docker-compose.yml "$NEW" | grep '^[<>]' | grep -v '^> *#' || true)
  [ "$changed" = ">       PGRST_DB_POOL_MAX_IDLETIME: '3600'" ] || { printf 'Unexpected difference; nothing changed:\n%s\n' "$changed"; exit 1; }
  cp -p docker-compose.yml "$OLD"
  cat "$NEW" > docker-compose.yml
  if dc config --quiet && dc up -d --no-deps rest && ready; then
    echo "OK: $(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$PROJECT-rest-1" | grep POOL_MAX_IDLETIME)"
    rm -f "$NEW"
  else
    echo 'FAILED: putting the old file back'
    cat "$OLD" > docker-compose.yml
    dc up -d --no-deps rest || true
    ready && echo 'Old setting is back and answering' || echo 'rest STILL NOT ANSWERING: check docker logs'
    exit 1
  fi
}
main </dev/null
APPLY
```

## 3. Check

```bash
curl -s https://bjeng.app/api/health
```

```bash
ssh liara-bj-vm 'docker ps --format "{{.Names}} | {{.Status}}"; docker logs --tail 5 bj-erp-rest-1; free -m | head -2'
```

Expect health `ok`, only `rest` restarted, and "Schema cache loaded" in its log. The owner opens Home
and Approvals once while signed in.

## 4. Merge the PR right after step 2

Until then every release is refused, because the server's file is ahead of `main`. That refusal is safe.
Merge with `[skip ci]` in the merge commit: there is nothing to deploy.

## Undo

```bash
ssh liara-bj-vm 'sudo -n bash -s' <<'UNDO'
main() {
  set -euo pipefail
  ROOT=${ROOT:-/opt/bj-erp} PROJECT=${PROJECT:-bj-erp} LOCK=${LOCK:-/run/lock/bj-liara-release.lock}
  exec 8>"$LOCK"; flock -n 8 || { echo 'A release is running; nothing changed'; exit 1; }
  cd "$ROOT"
  cat backups/compose-before-rest-pool.yml > docker-compose.yml
  docker compose --project-name "$PROJECT" --project-directory "$ROOT" -f docker-compose.yml -f docker-compose.liara.yml up -d --no-deps rest
}
main </dev/null
UNDO
```

Then check as in step 3, and revert the PR if it was merged. Use this undo only while no other change
to `docker-compose.yml` has gone live since.

## 5. Measure (after two working days)

Same reading of the `perf` log as on 2026-12-27: `app-layout` after ≥ 30 s of quiet was 585 / 705 / 915 ms
(p50 / p75 / p95), all loads 329 / 580 / 844. Expected for all loads: about 210 / 270 / 540.
