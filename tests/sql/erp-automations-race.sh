#!/usr/bin/env bash
# FR-105. Run LAST on a throwaway clone. Commits a synthetic company and two
# concurrent saves. The clone (including its fixture admin) must be dropped afterwards.
set -euo pipefail
db=${1:-}
[[ "$db" =~ ^x_[A-Za-z0-9_]+$ ]] || { echo "FAIL: expected a disposable x_ database" >&2; exit 2; }
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/{A,B}.log; rmdir "$tmp"' EXIT
pg() { scripts/local-stack.sh psql "$db" -XqAt -v ON_ERROR_STOP=1 "$@"; }
{
  sed -n '1,/^-- end race fixture/p' tests/sql/erp-automations-run.sql
  cat <<'SQL'
create schema race105;
create table race105.ids as select * from sl_fx;
create function race105.fx(text) returns uuid language sql as $$ select id from race105.ids where k=$1 $$;
create table race105.requests (k int primary key, rid uuid, op uuid, patch jsonb, token text);
do $$
declare
  rid uuid; op uuid; patch jsonb; d text; i int;
begin
  for i in 1..5 loop
    rid := gen_random_uuid(); op := gen_random_uuid();
    perform public.app_erp_create_row(pg_temp.fx('S'),rid, pg_temp.j('{"{s_title}":"Race","{s_cust}":["{customer}"]}')
      || jsonb_build_object(pg_temp.fx('nm'), jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'text','Sale'))));
    patch := pg_temp.j('{"{st}":"bid"}');
    begin
      perform public.app_erp_save_row(rid,1,1,patch,op);
      raise exception 'FAIL: no confirmation';
    exception when sqlstate 'PT409' then
      if sqlerrm <> 'erp: confirm' then raise; end if;
      get stacked diagnostics d = pg_exception_detail;
    end;
    insert into race105.requests values(i,rid,op,patch,d::jsonb->>'token');
  end loop;
  perform pg_temp.keep('delivery',public.app_erp_create_row(pg_temp.fx('D')));
  insert into race105.ids select * from sl_fx where k='delivery';
end $$;
create function race105.save(i int, who text, retry boolean) returns text language plpgsql as $$
declare req race105.requests; v jsonb; d text;
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',race105.fx(who),'role','authenticated')::text,true);
  if i=0 then
    v := public.app_erp_save_row(race105.fx('delivery'),1,1,
      jsonb_build_object(race105.fx('d_cust'),jsonb_build_array(race105.fx('customer'))));
    return 'delivery';
  end if;
  select * into strict req from race105.requests where k=i;
  v := public.app_erp_save_row(req.rid,1,1,req.patch,case when retry then req.op else gen_random_uuid() end,req.token);
  if jsonb_array_length(v->'created') is distinct from 1 then raise exception 'FAIL: expected one sale'; end if;
  return v#>>'{created,0,id}';
exception when sqlstate 'PT409' then
  get stacked diagnostics d = pg_exception_detail;
  if sqlerrm <> 'erp: conflict' then raise; end if;
  return d::jsonb->>'reason';
end $$;
commit;
SQL
} | pg >/dev/null

race() {
  local a=$1 b=$2 actor=$3 replay=$4 expected=$5 i=0
  pg >"$tmp/A.log" 2>&1 <<SQL &
set statement_timeout='12s';
begin;
select race105.save($a,'admin',true);
\echo READY
select pg_sleep(2);
commit;
SQL
  local pid=$!
  until grep -q READY "$tmp/A.log"; do
    i=$((i+1))
    if [ "$i" -gt 180 ] || ! kill -0 "$pid" 2>/dev/null; then cat "$tmp/A.log"; echo "FAIL A"; exit 1; fi
    sleep .05
  done
  pg >"$tmp/B.log" 2>&1 <<SQL || { cat "$tmp/B.log"; echo "FAIL B"; exit 1; }
set statement_timeout='12s';
select race105.save($b,'$actor',$replay);
SQL
  wait "$pid" || { cat "$tmp/A.log"; echo "FAIL A"; exit 1; }
  local first second
  first=$(head -1 "$tmp/A.log")
  second=$(head -1 "$tmp/B.log")
  [[ "$first" =~ ^[a-f0-9-]{36}$ ]] || { echo "FAIL A returned $first"; exit 1; }
  case "$expected" in
    conflict) [[ "$second" == cell ]] ;;
    different) [[ "$second" =~ ^[a-f0-9-]{36}$ && "$second" != "$first" ]] ;;
    replay) [[ "$second" == "$first" ]] ;;
    customer) [[ "$second" == delivery || "$second" == busy ]] ;;
  esac || { echo "FAIL $expected B returned $second"; exit 1; }
  local count=$((a>b?a:b))
  pg <<SQL
do \$\$
begin
  if (select count(*) from public.erp_rows where table_id=race105.fx('T')) <> $count
    or (select count(*) from public.erp_automation_runs where target_table_id=race105.fx('T')) <> $count
    or (select count(*) from public.erp_links where field_id=race105.fx('t_cust') and to_row=race105.fx('customer')) <> $count
    or (select count(*) from public.erp_rows where table_id=race105.fx('S') and cells->>race105.fx('st')::text='bid') <> $count
    or (select count(*) from public.erp_links where field_id=race105.fx('d_cust') and to_row=race105.fx('customer'))
         <> (case when '$second'='delivery' then 1 else 0 end) then
    raise exception 'FAIL $expected: inconsistent rows, runs or edges';
  end if;
end \$\$;
SQL
  echo "PASS $expected, $count sales"
}
race 1 1 editor false conflict
race 2 3 editor false different
race 4 4 admin true replay
race 5 0 admin false customer
