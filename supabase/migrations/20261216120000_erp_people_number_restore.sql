-- FR-105 addition (spec §13, owner test of 2026-12-16), part 1:
--   the person list of one table (D18), the number field of "Assigned work" (D19), rules after a restore (D21a).
-- Function bodies are those of schema.sql with the marked changes.

-- ================================================================ person list (D18, A35)
-- may this person (any person, not only the caller) open the table at all? Mirrors private.erp_can(…, 'view').
create function private.erp_person_sees(p_uid uuid, p_table uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select not coalesce(private.is_test_account(p_uid), false)
     and (coalesce(private.is_admin(p_uid), false)
          or (private.has_perm(p_uid, 'erp', 'read')
              and exists (select 1 from public.erp_table_access a join public.user_roles ur on ur.role_id = a.role_id
                           where a.table_id = p_table and ur.user_id = p_uid)));
$$;
revoke all on function private.erp_person_sees(uuid, uuid) from public, anon, authenticated;

drop function public.app_erp_people(text, integer);
CREATE OR REPLACE FUNCTION public.app_erp_people(p_search text DEFAULT ''::text, p_limit integer DEFAULT 20, p_table uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_lim int := least(50, greatest(1, coalesce(p_limit, 20)));
  v_k text := private.erp_name_key(p_search);
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p_table is not null and not private.erp_can(p_table, 'view') then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'full_name', t.full_name, 'active', t.active)
                                    order by t.full_name collate "fa-IR-x-icu", t.id)
      from (select p.id, p.full_name, p.active from public.profiles p
             where p.company_id = v_co and p.active and not private.is_test_account(p.id)
               and strpos(private.erp_name_key(p.full_name), v_k) > 0
                and (p_table is null or private.erp_person_sees(p.id, p_table))
             order by p.full_name collate "fa-IR-x-icu", p.id limit v_lim) t), '[]'::jsonb);
end; $$;
revoke all on function public.app_erp_people(text, integer, uuid) from public, anon;
grant execute on function public.app_erp_people(text, integer, uuid) to authenticated;

-- ================================================================ the number shown in "Assigned to me" (D19, A36)
CREATE OR REPLACE FUNCTION public.app_erp_save_table_work(p_table uuid, p jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_table public.erp_tables;
  v_finished jsonb := p->'finished'; v_reminders jsonb := p->'reminders'; v_options jsonb;
  v_r jsonb; v_seen text[] := '{}'; v_days numeric;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_table from public.erp_tables where id = p_table and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_table.retired_at is not null or exists (
    select from public.erp_modules where id = v_table.module_id and retired_at is not null) then
    perform private.erp_invalid('retired'); end if;

  if jsonb_typeof(p) is distinct from 'object' or v_finished is null
     or jsonb_typeof(v_reminders) is distinct from 'array' then perform private.erp_invalid('bad_work'); end if;
  if p - 'finished' - 'reminders' - 'number' <> '{}'::jsonb or jsonb_array_length(v_reminders) > 3 then
    perform private.erp_invalid('bad_work'); end if;
  if coalesce(p->'number', 'null'::jsonb) <> 'null'::jsonb and not exists (
       select from public.erp_fields f where f.table_id = p_table and f.active
         and f.type in ('text', 'number', 'auto_number') and f.id::text = p->>'number') then
    perform private.erp_invalid('bad_work'); end if;
  if v_finished <> 'null'::jsonb then
    if jsonb_typeof(v_finished) <> 'object' or jsonb_typeof(v_finished->'options') is distinct from 'array' then
      perform private.erp_invalid('bad_work'); end if;
    select f.config->'options' into v_options from public.erp_fields f
     where f.table_id = p_table and f.active and f.type = 'single_select' and f.id::text = v_finished->>'field_id';
    if not found or v_finished - 'field_id' - 'options' <> '{}'::jsonb
       or jsonb_array_length(v_finished->'options') = 0
       or jsonb_array_length(v_finished->'options') <> (select count(distinct o->>'id')
         from jsonb_array_elements(v_options) o where o->>'active' = 'true'
           and v_finished->'options' ? (o->>'id')) then
      perform private.erp_invalid('bad_work'); end if;
  end if;
  for v_r in select value from jsonb_array_elements(v_reminders) loop
    if jsonb_typeof(v_r) <> 'object' or jsonb_typeof(v_r->'days') is distinct from 'number' then
      perform private.erp_invalid('bad_work'); end if;
    v_days := (v_r->>'days')::numeric;
    if v_r - 'field_id' - 'days' <> '{}'::jsonb or v_days <> trunc(v_days) or v_days not between 0 and 60
       or v_r->>'field_id' = any(v_seen) or not exists (
         select from public.erp_fields f where f.table_id = p_table and f.active
           and f.type = 'date' and f.id::text = v_r->>'field_id') then
      perform private.erp_invalid('bad_work'); end if;
    v_seen := array_append(v_seen, v_r->>'field_id');
  end loop;
  if v_table.work is not distinct from p then return; end if;
  update public.erp_tables set work = p, updated_by = auth.uid(), updated_at = now() where id = p_table;
  perform private.erp_log('table', p_table, p_table, null, null, 'update', v_table.schema_version,
    jsonb_build_object('work', v_table.work), jsonb_build_object('work', p), null);
end; $$;

CREATE OR REPLACE FUNCTION public.app_erp_work(p_offset integer DEFAULT 0, p_limit integer DEFAULT 20) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_uid uuid := auth.uid(); v_co uuid := private.erp_company();
  v_today date := (now() at time zone 'Asia/Tehran')::date; v_result jsonb;
begin
  if not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit not between 1 and 100 then
    perform private.erp_invalid('bad_value'); end if;

  with mine as materialized (
    select r.id, r.table_id, r.cells, r.updated_at, r.auto_no,
           (a.seen_at is null and a.assigned_by is distinct from a.user_id) as is_new
      from public.erp_assignments a join public.erp_rows r on r.id = a.row_id
     where a.user_id = v_uid and a.company_id = v_co and r.deleted_at is null
  ), visible as materialized (
    select t.id, t.work, t.primary_field_id, nf.id as number_id, nf.type as number_type
      from (select distinct table_id from mine) m
      join public.erp_tables t on t.id = m.table_id
      join public.erp_modules mo on mo.id = t.module_id
      left join public.erp_fields nf on nf.id::text = t.work->>'number' and nf.table_id = t.id
     where t.company_id = v_co and t.retired_at is null and mo.retired_at is null and private.erp_can(t.id, 'view')
  ), items as materialized (
    select r.id, r.table_id, r.cells->t.primary_field_id::text as p, r.auto_no,
           case when t.number_id is null or t.number_type = 'auto_number' then r.auto_no::text
                else nullif(btrim(r.cells->>t.number_id::text), '') end as no,
           r.updated_at, r.is_new, d.field_id, d.due_date, d.state
      from mine r join visible t on t.id = r.table_id
      left join lateral (
        select reminder->>'field_id' as field_id, day.due_date, day.state
          from jsonb_array_elements(t.work->'reminders') reminder
          cross join lateral (select (r.cells->>(reminder->>'field_id'))::date as dt) dates
          cross join lateral (select dt as due_date,
             private.erp_due_state(dt, (reminder->>'days')::numeric::int, v_today) as state) day
         where day.state is not null order by day.due_date, field_id limit 1
      ) d on true
     where (t.work #> '{finished,options}' ? (r.cells->>(t.work #>> '{finished,field_id}'))) is not true
  ), page as (
    select i.*, row_number() over (order by case i.state when 'overdue' then 1 when 'due_soon' then 2 else 3 end,
      i.is_new desc, i.updated_at desc, i.id) as n from items i order by n offset p_offset limit p_limit
  )
  select jsonb_build_object(
    'totals', (select jsonb_build_object('all',count(*),'new',count(*) filter (where is_new),
      'overdue',count(*) filter (where state = 'overdue'),'due_soon',count(*) filter (where state = 'due_soon')) from items),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'table_id', q.table_id,
      'title', private.erp_row_title(q.id), 'p', q.p, 'auto_no', q.auto_no, 'no', q.no, 'new', q.is_new,
      'due', case when q.state is not null then jsonb_build_object(
        'field_id', q.field_id, 'date', q.due_date, 'state', q.state) end) order by q.n) from page q), '[]'::jsonb))
  into v_result;
  return v_result;
end; $$;

CREATE OR REPLACE FUNCTION private.erp_field_users(p_ids uuid[]) RETURNS text[]
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  with ids as (select coalesce(array_agg(v.fid::text), '{}'::text[]) as a from unnest(p_ids) as v(fid)),
  hits as (
    select coalesce(t.name_fa, t.name_en) || ' › ' || coalesce(f.name_fa, f.name_en) as nm, f.id
      from public.erp_fields f join public.erp_tables t on t.id = f.table_id, ids
     where f.company_id = private.erp_company() and f.active
       and ((f.type in ('lookup', 'rollup')
             and (f.config->>'link_field_id' = any(ids.a) or f.config->>'target_field_id' = any(ids.a)
                  or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                                     then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                              where c->>'field' = any(ids.a))))
            or (f.type = 'formula' and jsonb_typeof(f.config->'reads') = 'array' and f.config->'reads' ?| ids.a)
            or (f.type = 'city' and f.config->>'province_field_id' = any(ids.a))))
  select array_agg(h.nm order by h.nm collate "C", h.id) from (
    select hits.nm, hits.id from hits
    union all
    -- active automations that read or write one of these fields: "<table> › <rule>"
    select private.erp_automation_label(r.rid), r.rid from unnest(private.erp_automation_users(p_ids)) as r(rid)
    union all
    select coalesce(t.name_fa, t.name_en) || ' › #work', t.id from public.erp_tables t, ids
     where t.company_id = private.erp_company() and t.work is not null
       and (t.work #>> '{finished,field_id}' = any(ids.a) or t.work->>'number' = any(ids.a)
            or exists (select from jsonb_array_elements(t.work->'reminders') rem where rem->>'field_id' = any(ids.a)))) h;
$$;

-- ================================================================ restoring a table or module (D21a, A34)
-- Turns off (and logs) the active rules of these tables that can't run now, e.g. because their target is still retired.
create function private.erp_auto_restored(p_tables uuid[]) returns void
language plpgsql security definer set search_path to '' as $$
declare a public.erp_automations; v_old jsonb;
begin
  for a in select x.* from public.erp_automations x
            where x.company_id = private.erp_company() and x.active and x.table_id = any(p_tables) order by x.id for update loop
    if private.erp_automation_problem(a.id, false) is null then continue; end if;
    v_old := private.erp_automation_json(a.id);
    update public.erp_automations set active = false, version = version + 1, updated_at = now(), updated_by = auth.uid()
     where id = a.id;
    perform private.erp_log('automation', a.id, a.table_id, null, null, 'retire', a.version + 1, v_old,
      private.erp_automation_json(a.id), null);
  end loop;
end; $$;
revoke all on function private.erp_auto_restored(uuid[]) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.app_erp_retire_table(p_id uuid, p_retired boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_t public.erp_tables; v_oldj jsonb; v_names text[];
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_t from public.erp_tables where id = p_id and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if (v_t.retired_at is not null) = coalesce(p_retired, false) then return; end if;
  -- an active rule of a table that stays live creates rows here (read after this table is locked)
  if coalesce(p_retired, false) then
    select array_agg(private.erp_automation_label(a.id) order by private.erp_automation_label(a.id) collate "C", a.id) into v_names
      from public.erp_automations a
     where a.company_id = v_co and a.active and a.kind in ('create', 'update') and a.action ->> 'target_table_id' = p_id::text
       and a.table_id <> p_id
       and exists (select 1 from public.erp_tables st join public.erp_modules sm on sm.id = st.module_id
                    where st.id = a.table_id and st.retired_at is null and sm.retired_at is null);
    if v_names is not null then perform private.erp_invalid('in_use', null, array_length(v_names, 1), v_names); end if;
  end if;
  v_oldj := private.erp_table_json(p_id);
  update public.erp_tables set retired_at = case when p_retired then now() end, updated_at = now(),
    updated_by = auth.uid() where id = p_id;
  if not coalesce(p_retired, false) then perform private.erp_auto_restored(array[p_id]); end if;
  perform private.erp_log('table', p_id, p_id, null, null, case when p_retired then 'retire' else 'restore' end,
    null, v_oldj, private.erp_table_json(p_id), null);
end; $$;

CREATE OR REPLACE FUNCTION public.app_erp_retire_module(p_id uuid, p_retired boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_m public.erp_modules; v_oldj jsonb; v_names text[];
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_m from public.erp_modules where id = p_id and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if (v_m.retired_at is not null) = coalesce(p_retired, false) then return; end if;
  -- an active rule of a table that stays live (another module, not retired) creates rows in a table of this module
  if coalesce(p_retired, false) then
    select array_agg(private.erp_automation_label(a.id) order by private.erp_automation_label(a.id) collate "C", a.id) into v_names
      from public.erp_automations a
     where a.company_id = v_co and a.active and a.kind in ('create', 'update')
       and exists (select 1 from public.erp_tables tt where tt.id::text = a.action ->> 'target_table_id' and tt.module_id = p_id)
       and exists (select 1 from public.erp_tables st join public.erp_modules sm on sm.id = st.module_id
                    where st.id = a.table_id and st.module_id <> p_id and st.retired_at is null and sm.retired_at is null);
    if v_names is not null then perform private.erp_invalid('in_use', null, array_length(v_names, 1), v_names); end if;
  end if;
  v_oldj := private.erp_module_json(p_id);
  update public.erp_modules set retired_at = case when p_retired then now() end, updated_at = now(),
    updated_by = auth.uid() where id = p_id;
  if not coalesce(p_retired, false) then
    perform private.erp_auto_restored(array(select t.id from public.erp_tables t where t.module_id = p_id)); end if;
  perform private.erp_log('module', p_id, null, null, null, case when p_retired then 'retire' else 'restore' end,
    null, v_oldj, private.erp_module_json(p_id), null);
end; $$;
