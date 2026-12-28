#!/usr/bin/env bash
# FR-106. Run on a throwaway x_ database that has the migration: it COMMITS two synthetic companies
# and runs pairs of sessions against each other. The database must be dropped afterwards.
#   tests/sql/user-feedback-race.sh x_<name>
set -euo pipefail
db=${1:-}
[[ "$db" =~ ^x_[A-Za-z0-9_]+$ ]] || { echo "FAIL: expected a disposable x_ database" >&2; exit 2; }
cd "$(dirname "$0")/../.."
pg() { scripts/local-stack.sh psql "$db" -XqAt -v ON_ERROR_STOP=1 "$@"; }

pg >/dev/null <<'SQL'
begin;
create schema race106;
create table race106.ids(k text primary key, id uuid not null default gen_random_uuid());
insert into race106.ids(k) values ('company'),('full'),('admin'),('emp'),('emp2'),('emp3'),('one'),('two');
create function race106.fx(text) returns uuid language sql as $$ select id from race106.ids where k=$1 $$;
insert into public.companies(id,name) values(race106.fx('company'),'Feedback race fixture'),(race106.fx('full'),'Feedback race, nearly full');
insert into public.departments(company_id,name_fa,name_en,kind,code)
  values(race106.fx('company'),'الف','Race','office','FBR'),(race106.fx('full'),'ب','Race full','office','FBF');
insert into auth.users(id,email) select id,k||'@fb-race.invalid' from race106.ids where k in ('admin','emp','emp2','emp3');
insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name)
  select race106.fx(p.k),d.company_id,d.id,p.code,p.code,'Race '||p.k
    from (values ('admin','FBR','9990107001'),('emp','FBR','9990107002'),('emp2','FBF','9990107003'),('emp3','FBF','9990107004')) p(k,dept,code)
    join public.departments d on d.code=p.dept;
insert into public.user_roles(user_id,role) values(race106.fx('admin'),'admin'),(race106.fx('emp'),'employee'),
  (race106.fx('emp2'),'employee'),(race106.fx('emp3'),'employee');
create function race106.jpg() returns text language sql as $$
  select replace(encode('\xffd8ff'::bytea||decode(repeat('41',409597),'hex'),'base64'),E'\n','') $$;
create function race106.run(who text, what text) returns text language plpgsql as $$
declare v text;
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',race106.fx(who),'role','authenticated')::text,true);
  execute 'select '||what into v;
  return 'ok';
exception when raise_exception then return sqlerrm;
end $$;
-- 255 of the 256 largest images that fit. The filler compresses, so it takes little disk.
alter table private.user_feedback_images alter column data set storage extended;
insert into private.user_feedback(id,company_id,body,created_at) select gen_random_uuid(),race106.fx('full'),'filler',now() from generate_series(1,85);
insert into private.user_feedback_images
  select f.id,p,decode(race106.jpg(),'base64') from private.user_feedback f,generate_series(1,3) p;
commit;
SQL

# race LABEL WHO_A CALL_A WHO_B CALL_B EXPECTED_B: B starts while A's transaction is still open.
race() {
  local label=$1 first ready done_line second
  exec 3< <(pg 2>&1 <<SQL
set statement_timeout='15s';
begin;
select race106.run('$2',\$q\$$3\$q\$);
\echo READY
select pg_sleep(1);
commit;
\echo DONE
SQL
  )
  IFS= read -r -t 20 first <&3 || first='nothing'
  IFS= read -r -t 5 ready <&3 || ready=''
  [ "$first $ready" = 'ok READY' ] || { echo "FAIL $label: A returned $first $ready"; exit 1; }
  second=$(pg 2>&1 <<SQL
set statement_timeout='15s';
select race106.run('$4',\$q\$$5\$q\$);
SQL
  ) || { echo "FAIL $label: B: $second"; exit 1; }
  IFS= read -r -t 20 done_line <&3 || true # the empty result of pg_sleep
  IFS= read -r -t 20 done_line <&3 || true
  exec 3<&-
  [ "$done_line" = DONE ] || { echo "FAIL $label: A did not finish"; exit 1; }
  [ "$second" = "$6" ] || { echo "FAIL $label: B returned $second"; exit 1; }
}
check() {
  local got; got=$(pg -c "$2")
  [ "$got" = "$3" ] || { echo "FAIL $1: expected $3, got $got"; exit 1; }
  echo "PASS $1"
}
submit() { echo "public.app_submit_feedback($1,'x','{}',$2)::text"; }
clear="public.app_admin_feedback_clear(now()+interval '1 hour')::text"

for order in clear-first confirmation-first; do
  key=$([ "$order" = clear-first ] && echo one || echo two)
  pg -c "select race106.run('emp',\$q\$$(submit "race106.fx('$key')" 'array[race106.jpg()]')\$q\$)" >/dev/null
  ack="private.feedback_ack(jsonb_build_array(jsonb_build_object('id',race106.fx('$key'),'state','stored')))::text"
  if [ "$order" = clear-first ]; then race "$order" admin "$clear" admin "$ack" ok
  else race "$order" admin "$ack" admin "$clear" ok; fi
  check "$order: content gone, marker stays" "select (f.body is null)||' '||(f.cleared_at is not null)||' '||
    (select count(*) from private.user_feedback_images i where i.feedback_id=f.id)
    from private.user_feedback f where f.id=race106.fx('$key')" 'true true 0'
done

pg -c "select race106.run('emp',\$q\$$(submit 'gen_random_uuid()' "'{}'")\$q\$) from generate_series(1,9)" >/dev/null
race 'tenth place' emp "$(submit 'gen_random_uuid()' "'{}'")" emp "$(submit 'gen_random_uuid()' "'{}'")" 'feedback: daily limit'
check 'two sends for the 10th place: one stored' "select count(*) from private.user_feedback where user_id=race106.fx('emp')" 10

race 'storage edge' emp2 "$(submit 'gen_random_uuid()' 'array[race106.jpg()]')" emp3 "$(submit 'gen_random_uuid()' 'array[race106.jpg()]')" 'feedback: storage full'
check 'two sends for the last 400 KB: one stored' "select sum(octet_length(i.data)) from private.user_feedback_images i
  join private.user_feedback f on f.id=i.feedback_id where f.company_id=race106.fx('full')" 104857600
