#!/usr/bin/env bash
# FR-107. Run LAST on a throwaway clone: commits a synthetic company, then has one session hold a change open while
# another submits a form with "show only when", refreshes the market rate or creates a currency. Drop the clone afterwards.
set -euo pipefail
db=${1:-}
[[ "$db" =~ ^x_[A-Za-z0-9_]+$ ]] || { echo "FAIL: expected a disposable x_ database" >&2; exit 2; }
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/{A,B}.log; rmdir "$tmp"' EXIT
pg() { scripts/local-stack.sh psql "$db" -XqAt -v ON_ERROR_STOP=1 "$@"; }
{
  sed -n '1,/^-- end race fixture/p' tests/sql/erp-form-show-when.sql
  cat <<'SQL'
create schema race107;
create table race107.ids as select * from sl_fx;
create function race107.j(s text) returns text language plpgsql as $$
declare r record;
begin
  for r in select * from race107.ids loop s:=replace(s,'{'||r.k||'}',r.id::text); end loop;
  return s;
end $$;
-- One call as a person: 'ok <id>', or the reason of its refusal.
create function race107.call(p_who text,p_sql text) returns text language plpgsql as $$
declare v jsonb; d text;
begin
  perform set_config('request.jwt.claims',race107.j('{"sub":"{'||p_who||'}","role":"authenticated"}'),true);
  execute 'select to_jsonb('||race107.j(p_sql)||')' into v;
  return concat_ws(' ','ok',v->>'id');
exception when others then
  get stacked diagnostics d = pg_exception_detail;
  return coalesce(case when d like '{%' then d::jsonb->>'reason' end,sqlstate||' '||sqlerrm);
end $$;
create function race107.grid(p_row text,p_cells text) returns text language sql as $$
  select race107.call('editor',format('public.app_erp_save_row(%L,%s,1000000,%L::jsonb)','{'||p_row||'}',
    (select version from public.erp_rows where id=(select id from race107.ids where k=p_row)),p_cells)); $$;
-- Row version 1 and today's form and column versions: what a page opened before the other session's change holds.
create table race107.page as select f.id,f.version,t.schema_version from public.erp_forms f join public.erp_tables t on t.id=f.table_id;
create function race107.submit(p_who text,p_form text,p_row text,p_cells text) returns text language sql as $$
  select race107.call(p_who,format('public.app_erp_submit_form(%L,%s,%s,%L::jsonb,%L,1,null,null::jsonb)','{'||p_form||'}',p.version,p.schema_version,p_cells,'{'||p_row||'}'))
    from race107.page p where p.id=(select id from race107.ids where k=p_form); $$;
do $$
declare i int;
begin
  for i in 1..4 loop
    perform pg_temp.row('q'||i,'person',case i when 4 then '{"{t_title}":"Q","{bond}":true,"{days}":2,"{tag}":null,"{who}":"{editor}"}'
      else '{"{t_title}":"Q","{bond}":true,"{days}":2,"{tag}":null}' end);
  end loop;
  -- the created row and its currencies get their ids here
  insert into sl_fx select k,gen_random_uuid() from unnest(array['q5','q6','usd','eur','op','op6']) k;
  insert into race107.ids select * from sl_fx s where not exists (select 1 from race107.ids i where i.k=s.k);
end $$;
create or replace function private.erp_fx_job() returns boolean language sql stable security definer set search_path to '' as $$ select true $$;
commit;
SQL
} | pg >/dev/null
pg -c "select race107.call('admin','public.app_erp_save_currency(''{\"id\":\"{usd}\",\"iso_code\":\"USD\",\"name_fa\":\"Dollar\",\"decimals\":2,\"rate_source\":\"market\"}'')')" >/dev/null

# race LABEL  A's statement  B's statement  B's expected answer: A holds its transaction open while B runs.
race() {
  local i=0 got
  pg >"$tmp/A.log" 2>&1 <<SQL &
set statement_timeout='12s';
begin;
$2;
\echo READY
select pg_sleep(1.5);
commit;
SQL
  local pid=$!
  until grep -q READY "$tmp/A.log"; do
    i=$((i+1))
    if [ "$i" -gt 180 ] || ! kill -0 "$pid" 2>/dev/null; then cat "$tmp/A.log"; echo "FAIL $1: A"; exit 1; fi
    sleep .05
  done
  pg >"$tmp/B.log" 2>&1 <<SQL || { cat "$tmp/B.log"; echo "FAIL $1: B"; exit 1; }
set statement_timeout='12s';
$3;
SQL
  wait "$pid" || { cat "$tmp/A.log"; echo "FAIL $1: A"; exit 1; }
  head -1 "$tmp/A.log" | grep -Eq '^(ok|$)' || { cat "$tmp/A.log"; echo "FAIL $1: A was refused"; exit 1; }
  got=$(head -1 "$tmp/B.log")
  [[ "$got" == "$4" ]] || { echo "FAIL $1: expected $4, got $got"; exit 1; }
  echo "PASS $1"
}
is() { local got; got=$(pg -c "$2"); [[ "$got" == "$3" ]] || { echo "FAIL $1: expected $3, got $got"; exit 1; }; echo "PASS $1"; }

race 'a value filled while a submit hides its field' \
  "select race107.grid('q1','{\"{amount}\":500}')" \
  "select race107.submit('person','fu','q1','{\"{bond}\":false,\"{days}\":null}')" visibility
race 'the box unticked while a submit fills other fields' \
  "select race107.grid('q2','{\"{bond}\":false,\"{days}\":null}')" \
  "select race107.submit('person','fu','q2','{\"{t_title}\":\"Q2\"}')" visibility
race 'a field made an assignment while a submit clears it' \
  "select race107.call('admin','public.app_erp_save_field(''{\"id\":\"{who}\",\"table_id\":\"{T}\",\"type\":\"person\",\"name_en\":\"who\",\"config\":{\"assign\":true}}'')')" \
  "select race107.submit('editor','fu','q4','{\"{bond}\":false,\"{days}\":null,\"{who}\":null}')" schema
is 'the assignment stands' "select (cells->>(select id::text from race107.ids where k='who'))=(select id::text from race107.ids where k='editor') from public.erp_rows where id=(select id from race107.ids where k='q4')" t
pg -c "update public.erp_fields set config=config-'default' where id=(select id from race107.ids where k='tag')"
race 'a default given while a create sends no null for it' \
  "select race107.call('admin','public.app_erp_save_field(''{\"id\":\"{tag}\",\"table_id\":\"{T}\",\"type\":\"single_select\",\"name_en\":\"tag\",\"config\":{\"options\":[{\"id\":\"x\",\"name_en\":\"X\",\"name_fa\":\"X\"},{\"id\":\"y\",\"name_en\":\"Y\",\"name_fa\":\"Y\"}],\"default\":\"x\"}}'')')" \
  "select race107.submit('person','fn','q5','{\"{t_title}\":\"Q5\"}')" visibility

# The answer to the first Submit was lost and the page sends it again (same row id, same operation) while it still runs.
retry="select race107.call('person',format('public.app_erp_submit_form(%L,%s,%s,%L::jsonb,%L,null,%L)','{fn}',f.version,t.schema_version,'{\"{t_title}\":\"Q6\",\"{tag}\":null}','{q6}','{op6}')) from public.erp_forms f join public.erp_tables t on t.id=f.table_id where f.id=(select id from race107.ids where k='fn')"
race 'one Submit sent twice at once' "$retry" "$retry" "ok $(pg -c "select id from race107.ids where k='q6'")"
is 'one Submit, one history line' "select count(*) from public.erp_changes where row_id=(select id from race107.ids where k='q6') and op='create'" 1

create="select race107.call('admin','public.app_erp_save_currency(''{\"id\":\"{eur}\",\"client_op\":\"{op}\",\"iso_code\":\"EUR\",\"name_fa\":\"Euro\",\"decimals\":2,\"general_rate\":\"5\"}'')')"
race 'one currency created twice at once' "$create" "$create" "ok $(pg -c "select id from race107.ids where k='eur'")"
is 'one currency, one history line' "select count(*) from public.erp_changes where entity='currency' and entity_id=(select id from race107.ids where k='eur')" 1

if [[ $(pg -c "select to_regclass('net.http_request_queue') is not null") == t ]]; then
  pg -c "update private.erp_fx set tried_at=null,due=false,req_at=null; delete from net.http_request_queue"
  refresh="select race107.call('admin','public.app_erp_fx_refresh()')"
  race 'two refreshes at once' "$refresh" "$refresh" fx_busy
  is 'two requests, not four' "select count(*) from net.http_request_queue" 2
  pg -c "update private.erp_fx set req_nobitex=null,req_wallex=null,req_at=null,due=false,tried_at=null,ok_at=null; delete from net.http_request_queue;
    update public.erp_currencies set rate_source='manual' where id=(select id from race107.ids where k='usd')"
  race 'the job steps aside while a currency switches to Market' \
    "select race107.call('admin','public.app_erp_save_currency(''{\"id\":\"{usd}\",\"rate_source\":\"market\"}'')')" \
    "select private.erp_fx_tick(); select 'skipped '||count(*) from net.http_request_queue" ''
  is 'the switch asks for a reading' "select due from private.erp_fx" t
  pg -c "select private.erp_fx_tick()" >/dev/null
  is 'and the next run sends it' "select count(*) from net.http_request_queue" 2
else echo 'SKIP pg_net is not installed: the refresh races did not run'; fi
