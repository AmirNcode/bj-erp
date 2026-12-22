-- Visibility snapshot for scripts/rls-perf/equivalence.sh (scratch DBs x_* only).
-- Streamed inside the script's `begin; … rollback;`. Defines temp objects only.
-- Expects the session setting rlsperf.sample (0 = every caller).

create temp table seen(phase text, uid uuid, obj text, n bigint, h text);
create temp table ptext(phase text, policyname name, tablename name, qual text, with_check text);

-- Callers: every profile (active, inactive, test accounts) + one uuid with no profile.
create temp table callers(uid uuid primary key);
insert into callers
select id from public.profiles
where current_setting('rlsperf.sample')::int = 0
union
select id from (select id from public.profiles order by id
                limit nullif(current_setting('rlsperf.sample')::int, 0)) s
where current_setting('rlsperf.sample')::int > 0
union
select ur.user_id from public.user_roles ur join public.roles r on r.id = ur.role_id
where current_setting('rlsperf.sample')::int > 0 and r.system_key = 'admin'
union
select (select id from public.profiles where not active order by id limit 1)
where current_setting('rlsperf.sample')::int > 0
union
select (select id from public.profiles where private.is_test_account(id) order by id limit 1)
where current_setting('rlsperf.sample')::int > 0;
insert into callers values (gen_random_uuid());
delete from callers where uid is null;

-- Primary-key hash expression per public table (never whole rows: image columns).
create temp table tinfo(tablename name primary key, pk text);
insert into tinfo
select c.relname,
       (select string_agg(format('%I::text', a.attname), ', ' order by k.ord)
          from unnest(i.indkey) with ordinality k(attnum, ord)
          join pg_attribute a on a.attrelid = c.oid and a.attnum = k.attnum)
from pg_class c
join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
left join pg_index i on i.indrelid = c.oid and i.indisprimary
where c.relkind in ('r', 'p');

create function pg_temp.pk_hash_sql(p_table name) returns text
language plpgsql as $f$
declare v_pk text;
begin
  select pk into v_pk from tinfo where tablename = p_table;
  if v_pk is null then
    raise exception 'table % has no primary key: stop and report', p_table;
  end if;
  return format($q$select count(*), md5(coalesce(string_agg(concat_ws('|', %1$s), E'\n' order by concat_ws('|', %1$s)), ''))$q$, v_pk);
end $f$;

create function pg_temp.snap(p_phase text) returns void
language plpgsql as $f$
declare
  c record; o record; pol record;
  v_n bigint; v_h text; v_state text;
  v_cnt int := 0; v_tot int;
  v_reads text[];
begin
  select count(*) into v_tot from callers;
  insert into ptext
  select p_phase, policyname, tablename, qual, with_check
  from pg_policies where schemaname = 'public';

  -- Objects read as the caller: tables with a SELECT/ALL policy for authenticated (and a grant).
  create temp table if not exists robjs(obj text, sql text);
  truncate robjs;
  insert into robjs
  select t.tablename::text,
         pg_temp.pk_hash_sql(t.tablename) || format(' from public.%I', t.tablename)
  from (select distinct tablename from pg_policies
         where schemaname = 'public' and cmd in ('SELECT', 'ALL')
           and ('authenticated' = any(roles) or 'public' = any(roles))
         offset 0) t  -- offset 0: keep the planner from running has_table_privilege on toast tables
  where has_table_privilege('authenticated', format('public.%I', t.tablename), 'select');
  insert into robjs values
    ('view:team_leave_calendar',
     $q$select count(*), md5(coalesce(string_agg(x, E'\n' order by x), '')) from (select to_jsonb(t.*)::text x from public.team_leave_calendar t) s$q$),
    ('fn:app_approval_queue(pending)',
     $q$select count(*), md5(coalesce(string_agg(x, E'\n' order by x), '')) from (select e::text x from jsonb_array_elements(coalesce(public.app_approval_queue('pending')::jsonb, '[]'::jsonb)) e) s$q$);

  for c in select uid from callers order by uid loop
    v_cnt := v_cnt + 1;
    if v_cnt % 50 = 0 then
      raise notice '% phase: caller % of %', p_phase, v_cnt, v_tot;
    end if;
    perform set_config('request.jwt.claims',
      json_build_object('sub', c.uid, 'role', 'authenticated')::text, true);

    -- 1. reads as the caller
    for o in select obj, sql from robjs order by obj loop
      v_n := null; v_h := null;
      begin
        execute 'set local role authenticated';
        execute o.sql into v_n, v_h;
      exception when others then
        v_n := -1; v_h := sqlstate;
      end;
      execute 'reset role';
      insert into seen values (p_phase, c.uid, o.obj, v_n, v_h);
    end loop;

    -- 2. write predicates, evaluated as supabase_admin (claims set, so auth.uid() = caller)
    for pol in
      select policyname, tablename, qual, with_check from pg_policies
      where schemaname = 'public' and ('authenticated' = any(roles) or 'public' = any(roles))
        and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')
      order by tablename, policyname
    loop
      for o in
        select 'using' k, pol.qual p where pol.qual is not null
        union all
        select 'check', pol.with_check where pol.with_check is not null
      loop
        v_n := null; v_h := null;
        begin
          execute pg_temp.pk_hash_sql(pol.tablename)
                  || format(' from public.%I where %s', pol.tablename, o.p)
            into v_n, v_h;
        exception when others then
          v_n := -1; v_h := sqlstate;
        end;
        insert into seen values (p_phase, c.uid,
          'policy ' || pol.tablename || '.' || pol.policyname || ':' || o.k, v_n, v_h);
      end loop;
    end loop;
  end loop;
end $f$;
