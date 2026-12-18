-- FR-105 §6. Keep assignment dates and read status separate from the business row.
alter table public.erp_tables add column work jsonb;

create table public.erp_assignments (
  row_id uuid not null references public.erp_rows(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  company_id uuid not null references public.companies(id),
  assigned_at timestamptz not null default now(),
  assigned_by uuid references public.profiles(id) on delete set null,
  seen_at timestamptz,
  primary key (row_id, user_id)
);
create index erp_assignments_user_idx on public.erp_assignments(user_id);
alter table public.erp_assignments enable row level security;
revoke all on table public.erp_assignments from public, anon, authenticated;

-- The row trigger and table rebuild reconcile the same set (erp_is_assigned).
-- Keep surviving lines intact even when the builder rewrites every cell or the
-- person is assigned via a second field. An old cell may outlive its profile.
create function private.erp_assign_sync(p_table uuid, p_row uuid) returns void
language sql security definer set search_path to '' as $$
  with scope as materialized (
    select r.id, r.company_id, r.cells, r.deleted_at
      from public.erp_rows r
     where r.table_id = p_table and (p_row is null or r.id = p_row)
  ), wanted as materialized (
    select distinct r.id as row_id, p.id as user_id, r.company_id
      from scope r
      join public.erp_fields f on f.table_id = p_table and f.active and f.type = 'person'
        and f.config->>'assign' = 'true' and r.cells ? f.id::text
      cross join lateral jsonb_array_elements_text(
        case when jsonb_typeof(r.cells->f.id::text) = 'array' then r.cells->f.id::text
             else jsonb_build_array(r.cells->f.id::text) end) person(uid)
      join public.profiles p on p.company_id = r.company_id and p.id =
          case when person.uid ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then person.uid::uuid end
     where r.deleted_at is null
  ), removed as (
    delete from public.erp_assignments a using scope s
     where a.row_id = s.id and not exists (
       select from wanted w where w.row_id = a.row_id and w.user_id = a.user_id)
  )
  insert into public.erp_assignments(row_id, user_id, company_id, assigned_by, seen_at)
    select w.row_id, w.user_id, w.company_id, auth.uid(), case when p_row is null then now() end
      from wanted w
    on conflict (row_id, user_id) do nothing;
$$;

create function private.erp_assign_rebuild(p_table uuid) returns void
language sql security definer set search_path to '' as $$
  select private.erp_assign_sync(p_table, null);
$$;

create function private.erp_assign_row() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  perform private.erp_assign_sync(new.table_id, new.id);
  return new;
end; $$;

revoke all on function private.erp_assign_sync(uuid, uuid), private.erp_assign_rebuild(uuid),
  private.erp_assign_row() from public, anon, authenticated;

create trigger erp_assign_row after insert or update of cells, deleted_at on public.erp_rows
  for each row execute function private.erp_assign_row();

-- Backfill all tables as already seen, without changing rows or their history.
select private.erp_assign_rebuild(t.id) from public.erp_tables t;

create function private.erp_due_state(p_date date, p_days integer, p_today date) returns text
language sql immutable strict set search_path to '' as $$
  select case when p_date < p_today then 'overdue'
              when p_date <= p_today + p_days then 'due_soon' end;
$$;
revoke all on function private.erp_due_state(date, integer, date) from public, anon, authenticated;

create function public.app_erp_seen(p_row uuid) returns void
language plpgsql security definer set search_path to '' as $$
declare v_table uuid;
begin
  select r.table_id into v_table from public.erp_rows r where r.id = p_row and r.company_id = private.erp_company();
  if not private.erp_can(v_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  update public.erp_assignments set seen_at = now()
   where row_id = p_row and user_id = auth.uid() and seen_at is null;
end; $$;

create function public.app_erp_work(p_offset integer default 0, p_limit integer default 20) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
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
    select t.id, t.work, t.primary_field_id
      from (select distinct table_id from mine) m
      join public.erp_tables t on t.id = m.table_id
      join public.erp_modules mo on mo.id = t.module_id
     where t.company_id = v_co and t.retired_at is null and mo.retired_at is null and private.erp_can(t.id, 'view')
  ), items as materialized (
    select r.id, r.table_id, r.cells->t.primary_field_id::text as p, r.auto_no,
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
      'title', private.erp_row_title(q.id), 'p', q.p, 'auto_no', q.auto_no, 'new', q.is_new,
      'due', case when q.state is not null then jsonb_build_object(
        'field_id', q.field_id, 'date', q.due_date, 'state', q.state) end) order by q.n) from page q), '[]'::jsonb))
  into v_result;
  return v_result;
end; $$;

-- Work settings are separate from the grid schema. Changing reminders never
-- invalidates a draft row or changes the assignment's read state.
create function public.app_erp_save_table_work(p_table uuid, p jsonb) returns void
language plpgsql security definer set search_path to '' as $$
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
  if p - 'finished' - 'reminders' <> '{}'::jsonb or jsonb_array_length(v_reminders) > 3 then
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

revoke all on function public.app_erp_work(integer, integer), public.app_erp_seen(uuid),
  public.app_erp_save_table_work(uuid, jsonb) from public, anon;
grant execute on function public.app_erp_work(integer, integer), public.app_erp_seen(uuid),
  public.app_erp_save_table_work(uuid, jsonb) to authenticated;

create or replace function private.erp_table_json(p_id uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select jsonb_build_object('id', t.id, 'module_id', t.module_id, 'name_fa', t.name_fa, 'name_en', t.name_en,
    'position', t.position, 'retired', t.retired_at is not null, 'access', 'edit',
    'primary_field_id', t.primary_field_id, 'schema_version', t.schema_version, 'work', t.work)
    from public.erp_tables t where t.id = p_id;
$$;

create or replace function private.erp_field_users(p_ids uuid[]) RETURNS text[]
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
       and (t.work #>> '{finished,field_id}' = any(ids.a)
            or exists (select from jsonb_array_elements(t.work->'reminders') rem where rem->>'field_id' = any(ids.a)))) h;
$$;

create or replace function public.app_erp_save_field(p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_table uuid; v_tbl public.erp_tables; v_id uuid;
  v_old public.erp_fields; v_exists boolean; v_type text; v_fa text; v_en text; v_cfg jsonb; v_active boolean;
  v_kfa text; v_ken text; v_ver int; v_back bigint; v_oldj jsonb; v_new jsonb;
  v_peek public.erp_fields; v_other uuid; v_tgt public.erp_tables; v_rid uuid; v_rfa text; v_ren text; v_i int;
  v_rver int; v_n int; v_mult jsonb; v_lid text; v_rnew jsonb;
  v_to_multi boolean; v_row record; v_cellnew jsonb;
  v_gr uuid[] := '{}'; v_gp jsonb; v_gn text[]; v_gi uuid;
  v_has_next boolean := false; v_nn numeric; v_nmax bigint; v_oldnext bigint; v_start numeric := 1; v_nw jsonb; v_ow jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_table := nullif(p->>'table_id', '')::uuid;
    perform 1 from public.erp_tables where id = v_table and company_id = v_co;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
    -- peek (no lock yet) to learn which tables to lock
    select * into v_peek from public.erp_fields where id = v_id;
    if found and (v_peek.company_id <> v_co or v_peek.table_id <> v_table) then
      raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_type := case when v_peek.id is not null then v_peek.type else p->>'type' end;
    v_other := null;
    if v_type = 'link' then
      if v_peek.id is not null then v_other := (v_peek.config->>'target_table_id')::uuid;
      elsif jsonb_typeof(p->'config') = 'object' then v_other := nullif(p->'config'->>'target_table_id', '')::uuid; end if;
      perform private.erp_lock_tables(array[v_table, v_other], null);
    elsif v_type in ('lookup', 'rollup') then
      v_lid := coalesce(case when jsonb_typeof(p->'config') = 'object' then nullif(p->'config'->>'link_field_id', '') end,
                        v_peek.config->>'link_field_id');
      if v_lid is not null then
        select (l.config->>'target_table_id')::uuid into v_other from public.erp_fields l
         where l.id = v_lid::uuid and l.table_id = v_table and l.type = 'link';
      end if;
      perform private.erp_lock_tables(array[v_table], array[v_other]);
    else
      perform private.erp_lock_tables(array[v_table], null);
    end if;
    select * into v_tbl from public.erp_tables where id = v_table and company_id = v_co;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if v_tbl.retired_at is not null then perform private.erp_invalid('retired'); end if;
    select * into v_old from public.erp_fields where id = v_id;
    v_exists := found;
    if v_exists and (v_old.company_id <> v_co or v_old.table_id <> v_table) then
      raise exception 'erp: forbidden' using errcode = '42501'; end if;
    if v_exists then
      v_type := v_old.type;
      if nullif(p->>'type', '') is not null and p->>'type' <> v_old.type then
        perform private.erp_invalid('use_change_type', v_id); end if;
    else
      v_type := p->>'type';
      if v_type in ('created_at', 'created_by', 'updated_at', 'updated_by') then
        perform private.erp_invalid('automatic_column', v_id); end if;
      if v_type is null or v_type not in ('text','long_text','number','money','currency','date','single_select',
          'multi_select','checkbox','person','auto_number','link','lookup','rollup','formula',
          'email','url','phone','percent','duration','rating','province','city','names') then
        perform private.erp_invalid('bad_value'); end if;
    end if;
    v_fa := case when p ? 'name_fa' then nullif(btrim(coalesce(p->>'name_fa', '')), '') else v_old.name_fa end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    if v_en is null then perform private.erp_invalid('name_required', v_id); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80 then perform private.erp_invalid('too_long', v_id); end if;
    v_active := case when v_exists then v_old.active else true end;
    if v_active then
      v_kfa := nullif(private.erp_name_key(v_fa), ''); v_ken := nullif(private.erp_name_key(v_en), '');
      if exists (select 1 from public.erp_fields f
                  where f.table_id = v_table and f.active and f.id <> v_id
                    and (private.erp_name_key(f.name_fa) in (v_kfa, v_ken)
                         or private.erp_name_key(f.name_en) in (v_kfa, v_ken))) then
        perform private.erp_invalid('name_taken', v_id); end if;
    end if;
    if p ? 'config' and jsonb_typeof(p->'config') not in ('object', 'null') then
      perform private.erp_invalid('bad_value', v_id); end if;

    -- ---- create a link pair: owner field here, reverse field in the target table
    if v_type = 'link' and not v_exists then
      if v_other is null or jsonb_typeof(p->'config') is distinct from 'object' then
        perform private.erp_invalid('bad_value', v_id); end if;
      select * into v_tgt from public.erp_tables where id = v_other and company_id = v_co;
      if not found or v_other = v_table or v_tgt.retired_at is not null
         or exists (select 1 from public.erp_modules m where m.id = v_tgt.module_id and m.retired_at is not null)
        then perform private.erp_invalid('link_target', v_id); end if;
      v_mult := p->'config'->'multiple';
      if v_mult is not null and jsonb_typeof(v_mult) <> 'null' and jsonb_typeof(v_mult) <> 'boolean' then
        perform private.erp_invalid('bad_value', v_id); end if;
      v_mult := to_jsonb(coalesce(case when jsonb_typeof(v_mult) = 'boolean' then (v_mult #>> '{}')::boolean end, false));
      if (select count(*) from public.erp_fields where table_id = v_table
            and type not in ('created_at','created_by','updated_at','updated_by')) >= 200
         or (select count(*) from public.erp_fields where table_id = v_other
               and type not in ('created_at','created_by','updated_at','updated_by')) >= 200 then
        perform private.erp_invalid('too_many_fields', v_id); end if;
      v_rid := coalesce(nullif(p->>'reverse_id', '')::uuid, gen_random_uuid());
      v_rfa := v_tbl.name_fa; v_ren := v_tbl.name_en; v_i := 1;
      loop
        exit when not exists (select 1 from public.erp_fields f
                               where f.table_id = v_other and f.active
                                 and (private.erp_name_key(f.name_fa) in (nullif(private.erp_name_key(v_rfa), ''), nullif(private.erp_name_key(v_ren), ''))
                                      or private.erp_name_key(f.name_en) in (nullif(private.erp_name_key(v_rfa), ''), nullif(private.erp_name_key(v_ren), ''))));
        v_i := v_i + 1;
        v_rfa := case when v_tbl.name_fa is null then null
                      else left(v_tbl.name_fa, 80 - char_length(' ' || v_i)) || ' ' || v_i end;
        v_ren := left(v_tbl.name_en, 80 - char_length(' ' || v_i)) || ' ' || v_i;
      end loop;
      insert into public.erp_fields(id, company_id, table_id, type, name_fa, name_en, config, position, created_by, updated_by)
        values (v_id, v_co, v_table, 'link', v_fa, v_en,
          jsonb_build_object('target_table_id', v_other, 'reverse_field_id', v_rid, 'multiple', v_mult, 'owner', true),
          (select coalesce(max(position), -1) + 1 from public.erp_fields where table_id = v_table), auth.uid(), auth.uid());
      insert into public.erp_fields(id, company_id, table_id, type, name_fa, name_en, config, position, created_by, updated_by)
        values (v_rid, v_co, v_other, 'link', v_rfa, v_ren,
          jsonb_build_object('target_table_id', v_table, 'reverse_field_id', v_id, 'multiple', true, 'owner', false),
          (select coalesce(max(position), -1) + 1 from public.erp_fields where table_id = v_other), auth.uid(), auth.uid());
      update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
        where id = v_table returning schema_version into v_ver;
      update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
        where id = v_other returning schema_version into v_rver;
      v_new := private.erp_field_json(v_id);
      v_rnew := private.erp_field_json(v_rid);
      perform private.erp_log('field', v_id, v_table, null, v_id, 'create', v_ver, null, v_new, v_op);
      perform private.erp_log('field', v_rid, v_other, null, v_rid, 'create', v_rver, null, v_rnew, v_op);
      perform private.erp_op_put(v_op, 'save_field', v_new);
      return v_new;
    end if;

    -- the first Province / City field of a company whose city list was never seeded seeds it (as Sales does)
    if not v_exists and v_type in ('province', 'city') then perform private.erp_places_seed(v_co); end if;
    v_cfg := private.erp_field_config(v_type, case when jsonb_typeof(p->'config') = 'object' then p->'config' end,
      case when v_exists then v_old.config end, v_table, v_id);
    -- An option counted as finished must stay active while the table uses it.
    if v_tbl.work #>> '{finished,field_id}' = v_id::text and exists (
      select from jsonb_array_elements_text(v_tbl.work #> '{finished,options}') as needed(opt)
       where not exists (select from jsonb_array_elements(v_cfg->'options') o
                          where o->>'id' = needed.opt and o->>'active' = 'true')) then
      perform private.erp_invalid('in_use', v_id, 1, array[coalesce(v_tbl.name_fa, v_tbl.name_en) || ' › #work']);
    end if;
    -- automations (FR-105): the active rules using this field that are sound now; checked again after the write
    if v_exists and v_cfg is distinct from v_old.config then
      select coalesce(array_agg(r.rid), '{}') into v_gr
        from unnest(coalesce(private.erp_automation_users(array[v_id]), '{}'::uuid[])) as r(rid)
       where private.erp_automation_problem(r.rid, true) is null;
    end if;
    -- ---- Next number (existing auto_number only) / Start number (on create); neither is stored in config
    v_has_next := coalesce(jsonb_typeof(p->'config') = 'object' and p->'config' ? 'next_number', false);
    if v_has_next then
      if not v_exists or v_type <> 'auto_number' or jsonb_typeof(p->'config'->'next_number') is distinct from 'number' then
        perform private.erp_invalid('bad_value', v_id); end if;
      v_nn := (p->'config'->>'next_number')::numeric;
      if v_nn <> trunc(v_nn) or v_nn < 1 or v_nn > 999999999 then perform private.erp_invalid('bad_value', v_id); end if;
      select coalesce(max(r.auto_no), 0) into v_nmax from public.erp_rows r where r.table_id = v_table;
      if v_nn <= v_nmax then
        raise exception 'erp: invalid input' using errcode = '22023', detail = jsonb_strip_nulls(jsonb_build_object(
          'reason', 'next_number_low', 'field_id', v_id, 'max', v_nmax))::text;
      end if;
      v_oldnext := v_tbl.auto_seq + 1;
      update public.erp_tables set auto_seq = v_nn - 1 where id = v_table;
    end if;
    if v_type = 'auto_number' and not v_exists and jsonb_typeof(p->'config') = 'object' and p->'config' ? 'start_number'
       and jsonb_typeof(p->'config'->'start_number') <> 'null' then
      if jsonb_typeof(p->'config'->'start_number') <> 'number' then perform private.erp_invalid('bad_value', v_id); end if;
      v_start := (p->'config'->>'start_number')::numeric;
      if v_start <> trunc(v_start) or v_start < 1 or v_start > 999999999 then perform private.erp_invalid('bad_value', v_id); end if;
    end if;
    -- ---- edit a link: switching "several rows" off needs every cell on this side to hold at most one
    if v_type = 'link' and v_exists and v_old.config->>'multiple' = 'true' and v_cfg->>'multiple' = 'false' then
      if v_old.config->>'owner' = 'true' then
        select count(*) into v_n from (select 1 from public.erp_links l
          where l.field_id = v_id and l.deleted_at is null group by l.from_row having count(*) > 1) g;
      else
        select count(*) into v_n from (select 1 from public.erp_links l
          where l.field_id = (v_old.config->>'reverse_field_id')::uuid and l.deleted_at is null
          group by l.to_row having count(*) > 1) g;
      end if;
      if v_n > 0 then perform private.erp_invalid('link_single', v_id, v_n); end if;
    end if;
    -- ---- edit a person field: switching "several people" rewrites every cell (string <-> one-item array)
    if v_type = 'person' and v_exists
       and coalesce(v_old.config->>'multiple', 'false') is distinct from coalesce(v_cfg->>'multiple', 'false') then
      v_to_multi := v_cfg->>'multiple' = 'true';
      perform 1 from (select x.id from public.erp_rows x
                       where x.table_id = v_table and x.deleted_at is null and x.cells ? v_id::text
                       order by x.id for update) l;
      if not v_to_multi then
        select count(*) into v_n from public.erp_rows x
         where x.table_id = v_table and x.deleted_at is null and jsonb_typeof(x.cells -> v_id::text) = 'array'
           and jsonb_array_length(x.cells -> v_id::text) > 1;
        if v_n > 0 then perform private.erp_invalid('person_single', v_id, v_n); end if;
        if exists (select 1 from public.erp_fields f
                    where f.company_id = v_co and f.active and f.type = 'rollup'
                      and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                                          then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                                   where c->>'field' = v_id::text and c->>'op' = 'all_of')) then
          perform private.erp_invalid('in_use', v_id, null, (
            select array_agg(coalesce(t.name_fa, t.name_en) || ' › ' || coalesce(f.name_fa, f.name_en) order by coalesce(t.name_fa, t.name_en) collate "C", f.id)
              from public.erp_fields f join public.erp_tables t on t.id = f.table_id
             where f.company_id = v_co and f.active and f.type = 'rollup'
               and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                                   then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                            where c->>'field' = v_id::text and c->>'op' = 'all_of')));
        end if;
      end if;
      for v_row in select x.id, x.cells -> v_id::text as cell, x.version from public.erp_rows x
                    where x.table_id = v_table and x.deleted_at is null
                      and jsonb_typeof(x.cells -> v_id::text) = (case when v_to_multi then 'string' else 'array' end)
                    order by x.created_at, x.id loop
        v_cellnew := case when v_to_multi then jsonb_build_array(v_row.cell) else v_row.cell -> 0 end;
        update public.erp_rows set cells = jsonb_set(cells, array[v_id::text], v_cellnew), version = version + 1
          where id = v_row.id;
        perform private.erp_log('row', v_row.id, v_table, v_row.id, v_id, 'update', v_row.version + 1,
          v_row.cell, v_cellnew, v_op);
      end loop;
    end if;
    if not v_exists then
      if (select count(*) from public.erp_fields where table_id = v_table
            and type not in ('created_at','created_by','updated_at','updated_by')) >= 200 then
        perform private.erp_invalid('too_many_fields', v_id); end if;
      if v_type = 'auto_number' and exists (select 1 from public.erp_fields where table_id = v_table
                                              and type = 'auto_number') then
        perform private.erp_invalid('auto_exists', v_id); end if;
      insert into public.erp_fields(id, company_id, table_id, type, name_fa, name_en, config, position, created_by, updated_by)
        values (v_id, v_co, v_table, v_type, v_fa, v_en, v_cfg,
          (select coalesce(max(position), -1) + 1 from public.erp_fields where table_id = v_table),
          auth.uid(), auth.uid());
      if v_type = 'auto_number' then
        with n as (select r.id, row_number() over (order by r.created_at, r.id) rn
                     from public.erp_rows r where r.table_id = v_table)
        update public.erp_rows r set auto_no = v_start - 1 + n.rn from n where r.id = n.id;
        get diagnostics v_back = row_count;
        update public.erp_tables set auto_seq = v_start - 1 + v_back where id = v_table;
      end if;
    else
      v_oldj := private.erp_field_json(v_id);
      update public.erp_fields set name_fa = v_fa, name_en = v_en, config = v_cfg, updated_at = now(),
        updated_by = auth.uid() where id = v_id;
    end if;
    update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
      where id = v_table returning schema_version into v_ver;
    if coalesce(array_length(v_gr, 1), 0) > 0 then
      for v_gi in select g.x from unnest(v_gr) as g(x) order by g.x loop
        v_gp := private.erp_automation_problem(v_gi, true);
        if v_gp is not null and v_gp ->> 'reason' = 'rule_default' then
          perform private.erp_invalid('rule_default', nullif(v_gp ->> 'field_id', '')::uuid, null,
            array[private.erp_automation_label(v_gi)]);
        end if;
      end loop;
      select array_agg(private.erp_automation_label(g.x) order by private.erp_automation_label(g.x) collate "C", g.x) into v_gn
        from unnest(v_gr) as g(x) where private.erp_automation_problem(g.x, true) is not null;
      if v_gn is not null then perform private.erp_invalid('in_use', v_id, array_length(v_gn, 1), v_gn); end if;
    end if;
    if v_type = 'person' and v_exists and (v_old.config->'assign' is distinct from v_cfg->'assign'
       or v_old.config->'multiple' is distinct from v_cfg->'multiple') then
      perform private.erp_assign_rebuild(v_table);
    end if;
    v_new := private.erp_field_json(v_id);
    v_nw := v_new || case when v_back is not null then jsonb_build_object('backfilled', v_back) else '{}'::jsonb end
                  || case when v_has_next then jsonb_build_object('next_number', v_nn) else '{}'::jsonb end;
    v_ow := case when v_has_next then v_oldj || jsonb_build_object('next_number', v_oldnext) else v_oldj end;
    perform private.erp_log('field', v_id, v_table, null, v_id, case when v_exists then 'update' else 'create' end, v_ver,
      v_ow, v_nw, v_op);
    perform private.erp_op_put(v_op, 'save_field', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

create or replace function public.app_erp_retire_field(p_id uuid, p_active boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_table uuid; v_f public.erp_fields; v_t public.erp_tables; v_names text[];
  v_ver int; v_oldj jsonb; v_cur uuid;
  v_peek public.erp_fields; v_other uuid; v_rid uuid; v_r public.erp_fields; v_rt public.erp_tables; v_rver int;
  v_roldj jsonb; v_need uuid[]; v_chk jsonb; v_cfg jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_peek from public.erp_fields where id = p_id and company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  v_table := v_peek.table_id;
  if v_peek.type = 'link' then
    v_other := (v_peek.config->>'target_table_id')::uuid; v_rid := (v_peek.config->>'reverse_field_id')::uuid;
    perform private.erp_lock_tables(array[v_table, v_other], null);
  elsif v_peek.type in ('lookup', 'rollup') then
    select (l.config->>'target_table_id')::uuid into v_other from public.erp_fields l
     where l.id = (v_peek.config->>'link_field_id')::uuid;
    perform private.erp_lock_tables(array[v_table], array[v_other]);
  else
    perform private.erp_lock_tables(array[v_table], null);
  end if;
  select * into v_t from public.erp_tables where id = v_table;
  select * into v_f from public.erp_fields where id = p_id;
  if v_f.type in ('created_at', 'created_by', 'updated_at', 'updated_by') then
    perform private.erp_invalid('automatic_column', p_id); end if;
  p_active := coalesce(p_active, false);
  if v_f.active = p_active then return; end if;

  -- ---- a link pair retires / restores as one
  if v_f.type = 'link' then
    select * into v_r from public.erp_fields where id = v_rid;
    select * into v_rt from public.erp_tables where id = v_other;
    if not p_active then
      v_names := private.erp_field_users(array[p_id, v_rid]);
      if v_names is not null then perform private.erp_invalid('in_use', p_id, array_length(v_names, 1), v_names); end if;
    else
      if v_t.retired_at is not null or v_rt.retired_at is not null
         or exists (select 1 from public.erp_modules m where m.id in (v_t.module_id, v_rt.module_id) and m.retired_at is not null) then
        perform private.erp_invalid('retired', p_id); end if;
      if exists (select 1 from public.erp_fields f where f.table_id = v_table and f.active and f.id <> p_id
                  and (private.erp_name_key(f.name_fa) in (nullif(private.erp_name_key(v_f.name_fa), ''), nullif(private.erp_name_key(v_f.name_en), ''))
                       or private.erp_name_key(f.name_en) in (nullif(private.erp_name_key(v_f.name_fa), ''), nullif(private.erp_name_key(v_f.name_en), '')))) then
        perform private.erp_invalid('name_taken', p_id); end if;
      if exists (select 1 from public.erp_fields f where f.table_id = v_other and f.active and f.id <> v_rid
                  and (private.erp_name_key(f.name_fa) in (nullif(private.erp_name_key(v_r.name_fa), ''), nullif(private.erp_name_key(v_r.name_en), ''))
                       or private.erp_name_key(f.name_en) in (nullif(private.erp_name_key(v_r.name_fa), ''), nullif(private.erp_name_key(v_r.name_en), '')))) then
        perform private.erp_invalid('name_taken', v_rid); end if;
    end if;
    v_oldj := private.erp_field_json(p_id); v_roldj := private.erp_field_json(v_rid);
    update public.erp_fields set active = p_active, updated_at = now(), updated_by = auth.uid()
      where id in (p_id, v_rid);
    update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
      where id = v_table returning schema_version into v_ver;
    update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
      where id = v_other returning schema_version into v_rver;
    perform private.erp_log('field', p_id, v_table, null, p_id, case when p_active then 'restore' else 'retire' end, v_ver,
      v_oldj, private.erp_field_json(p_id), null);
    perform private.erp_log('field', v_rid, v_other, null, v_rid, case when p_active then 'restore' else 'retire' end, v_rver,
      v_roldj, private.erp_field_json(v_rid), null);
    return;
  end if;

  if not p_active then
    if v_t.primary_field_id = p_id then perform private.erp_invalid('primary_retire', p_id); end if;
    if v_f.type = 'currency' then
      select array_agg(coalesce(m.name_fa, m.name_en) order by m.position, m.id) into v_names from public.erp_fields m
       where m.table_id = v_table and m.type = 'money' and m.active and m.config->>'currency_field_id' = p_id::text;
      -- a money formula counts its currency field too
      v_names := coalesce(v_names, '{}'::text[]) || coalesce((select array_agg(coalesce(m.name_fa, m.name_en) order by m.position, m.id)
        from public.erp_fields m where m.table_id = v_table and m.type = 'formula' and m.active
         and m.config->>'currency_field_id' = p_id::text), '{}'::text[]);
      if cardinality(v_names) = 0 then v_names := null; end if;
      if v_names is not null then perform private.erp_invalid('currency_in_use', p_id, array_length(v_names, 1), v_names); end if;
    end if;
    v_names := private.erp_field_users(array[p_id]);
    if v_names is not null then perform private.erp_invalid('in_use', p_id, array_length(v_names, 1), v_names); end if;
  else
    if exists (select 1 from public.erp_fields f where f.table_id = v_table and f.active and f.id <> p_id
                and (private.erp_name_key(f.name_fa) in (nullif(private.erp_name_key(v_f.name_fa), ''), nullif(private.erp_name_key(v_f.name_en), ''))
                     or private.erp_name_key(f.name_en) in (nullif(private.erp_name_key(v_f.name_fa), ''), nullif(private.erp_name_key(v_f.name_en), '')))) then
      perform private.erp_invalid('name_taken', p_id); end if;
    if v_f.type = 'money' then
      v_cur := (v_f.config->>'currency_field_id')::uuid;
      if not exists (select 1 from public.erp_fields c where c.id = v_cur and c.table_id = v_table
                        and c.type = 'currency' and c.active) then
        perform private.erp_invalid('bad_value', p_id); end if;
    end if;
    if v_f.type = 'city' then
      -- the Province field it follows must be active and still a Province field
      if not exists (select 1 from public.erp_fields pf where pf.id = (v_f.config->>'province_field_id')::uuid
                        and pf.table_id = v_table and pf.type = 'province' and pf.active) then
        perform private.erp_invalid('retired', p_id); end if;
    end if;
    if v_f.type in ('lookup', 'rollup') then
      -- every field it reads must be active: its link (and that link's reverse), its target, its condition fields
      v_need := array[(v_f.config->>'link_field_id')::uuid, (v_f.config->>'target_field_id')::uuid];
      v_need := v_need || coalesce((select array_agg((l.config->>'reverse_field_id')::uuid) from public.erp_fields l
                                     where l.id = (v_f.config->>'link_field_id')::uuid), '{}'::uuid[]);
      v_need := v_need || coalesce((select array_agg((c->>'field')::uuid)
                                      from jsonb_array_elements(case when jsonb_typeof(v_f.config #> '{condition,conds}') = 'array'
                                                                     then v_f.config #> '{condition,conds}' else '[]'::jsonb end) c), '{}'::uuid[]);
      if exists (select 1 from public.erp_fields x where x.id = any(v_need) and not x.active) then
        perform private.erp_invalid('retired', p_id); end if;
      -- its formula target may have changed kind while it was retired: validate it again as on save
      perform private.erp_field_config(v_f.type, null, v_f.config, v_table, p_id);
    end if;
    if v_f.type = 'formula' then
      -- every field it reads must be active; then re-derive kind / currency / reads from today's fields
      if exists (select 1 from jsonb_array_elements_text(coalesce(v_f.config->'reads', '[]'::jsonb)) r
                  join public.erp_fields x on x.id = r::uuid where not x.active) then
        perform private.erp_invalid('retired', p_id); end if;
      v_chk := private.erp_formula_check(v_table, p_id, v_f.config->'ast');
      v_cfg := (v_f.config - 'currency_field_id') || jsonb_build_object('kind', v_chk->>'kind', 'reads', v_chk->'reads')
        || case when v_chk ? 'currency_field_id' then jsonb_build_object('currency_field_id', v_chk->'currency_field_id')
                else '{}'::jsonb end;
    end if;
  end if;
  v_oldj := private.erp_field_json(p_id);
  update public.erp_fields set active = p_active, config = coalesce(v_cfg, config), updated_at = now(), updated_by = auth.uid()
    where id = p_id;
  update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
    where id = v_table returning schema_version into v_ver;
  perform private.erp_log('field', p_id, v_table, null, p_id, case when p_active then 'restore' else 'retire' end, v_ver,
    v_oldj, private.erp_field_json(p_id), null);
  if v_f.type = 'person' then perform private.erp_assign_rebuild(v_table); end if;
end; $$;

create or replace function public.app_erp_change_type(p_field uuid, p_type text, p_config jsonb, p_dry_run boolean) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_fields; v_tbl public.erp_tables; v_ok boolean; v_cfg jsonb;
  v_in jsonb; v_dec int := 0; v_map jsonb := '{}'; v_opts jsonb := '[]'; v_n int := 0; v_s text; v_k text;
  r record; v_new jsonb; v_good int := 0; v_bad int := 0; v_fail jsonb := '[]'; v_changes jsonb := '[]'; e jsonb;
  v_ver int; v_rv int; v_fid text; v_names text[]; v_reason text;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  begin
    select * into v_f from public.erp_fields where id = p_field and company_id = v_co;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    select * into v_tbl from public.erp_tables where id = v_f.table_id for update;
    select * into v_f from public.erp_fields where id = p_field;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    if not v_f.active then perform private.erp_invalid('retired', p_field); end if;
    if v_f.type in ('created_at', 'created_by', 'updated_at', 'updated_by')
       or p_type in ('created_at', 'created_by', 'updated_at', 'updated_by') then
      perform private.erp_invalid('automatic_column', p_field); end if;
    -- links, lookups and rollups never change type, to or from (C5); a field a lookup / rollup reads keeps its type
    if v_f.type in ('link', 'lookup', 'rollup', 'formula', 'names') or p_type in ('link', 'lookup', 'rollup', 'formula', 'names') then
      perform private.erp_invalid('type_unsupported', p_field); end if;
    v_names := private.erp_field_users(array[p_field]);
    if v_names is not null then perform private.erp_invalid('in_use', p_field, array_length(v_names, 1), v_names); end if;
    if p_type is null or p_type not in ('text','long_text','number','money','currency','date','single_select',
        'multi_select','checkbox','person','auto_number','email','url','phone','percent','duration','rating',
        'province','city') then
      perform private.erp_invalid('bad_value', p_field); end if;
    if p_config is not null and jsonb_typeof(p_config) not in ('object', 'null') then
      perform private.erp_invalid('bad_value', p_field); end if;
    v_in := case when jsonb_typeof(p_config) = 'object' then p_config end;
    v_fid := p_field::text;

    v_ok := case
      when v_f.type in ('currency', 'auto_number') or p_type in ('currency', 'auto_number') then false
      when p_type = v_f.type then false
      when p_type = 'text' then true
      when p_type in ('long_text', 'date') then v_f.type = 'text'
      when p_type in ('email', 'url', 'phone') then v_f.type = 'text'
      when p_type in ('percent', 'rating') then v_f.type = 'number'
      when p_type = 'number' then v_f.type in ('text', 'money', 'percent')
      when p_type = 'money' then v_f.type = 'number'
      when p_type = 'single_select' then v_f.type in ('text', 'multi_select')
      when p_type = 'multi_select' then v_f.type = 'single_select'
      else false end;
    if not v_ok then perform private.erp_invalid('type_unsupported', p_field); end if;
    if v_tbl.primary_field_id = p_field and p_type not in ('text', 'number', 'date') then
      perform private.erp_invalid('primary_type', p_field); end if;

    -- the new config
    if p_type in ('single_select', 'multi_select') and v_f.type in ('single_select', 'multi_select') then
      v_cfg := v_f.config - 'default';
      -- the default follows: one id -> a one-item list; a list of exactly one id -> that id; several ids -> dropped
      if p_type = 'multi_select' and jsonb_typeof(v_f.config->'default') = 'string' then
        v_cfg := v_cfg || jsonb_build_object('default', jsonb_build_array(v_f.config->'default'));
      elsif p_type = 'single_select' and jsonb_typeof(v_f.config->'default') = 'array'
            and jsonb_array_length(v_f.config->'default') = 1 then
        v_cfg := v_cfg || jsonb_build_object('default', v_f.config->'default'->0);
      end if;
    elsif p_type = 'single_select' then
      for r in select x.cells ->> v_fid as v from public.erp_rows x
                where x.table_id = v_tbl.id and x.deleted_at is null and jsonb_typeof(x.cells -> v_fid) = 'string'
                order by x.created_at, x.id loop
        v_s := btrim(r.v); v_k := private.erp_name_key(v_s);
        if v_k = '' or char_length(v_s) > 80 or v_map ? v_k then continue; end if;
        v_n := v_n + 1;
        v_map := v_map || jsonb_build_object(v_k, 'o' || v_n);
        v_opts := v_opts || jsonb_build_array(jsonb_build_object('id', 'o' || v_n, 'name_fa', v_s, 'name_en', null,
          'color', 'gray', 'active', true));
      end loop;
      if v_n > 500 then perform private.erp_invalid('too_many_options', p_field, v_n); end if;
      v_cfg := private.erp_field_config('single_select', jsonb_build_object('options', v_opts), null, v_tbl.id, p_field);
    elsif p_type in ('number', 'money') then
      v_cfg := private.erp_field_config(p_type, coalesce(v_f.config, '{}'::jsonb) || coalesce(v_in, '{}'::jsonb),
        null, v_tbl.id, p_field);
    elsif p_type in ('percent', 'rating') then
      v_cfg := private.erp_field_config(p_type, v_in, null, v_tbl.id, p_field);
    else
      v_cfg := private.erp_field_config(p_type, null, null, v_tbl.id, p_field);
    end if;
    if p_type in ('number', 'percent') then v_dec := coalesce((v_cfg ->> 'decimals')::int, 0); end if;
    -- a rating target carries its max in v_dec (erp_convert_cell)
    if p_type = 'rating' then v_dec := (v_cfg ->> 'max')::int; end if;
    v_reason := case
      when p_type in ('email', 'url', 'phone', 'percent', 'rating') then 'bad_' || p_type
      when p_type = 'number' and v_f.type = 'text' then 'not_number'
      when p_type = 'date' then 'not_date'
      when p_type = 'text' and v_f.type = 'long_text' then 'too_long'
      when p_type = 'single_select' and v_f.type = 'text' then 'no_option'
      when p_type = 'single_select' and v_f.type = 'multi_select' then 'several_options'
      else 'not_convertible' end;

    -- convert (rows locked in id order, after the table row)
    perform 1 from (select x.id from public.erp_rows x where x.table_id = v_tbl.id and x.deleted_at is null
                     order by x.id for update) l;
    for r in select x.id, x.cells -> v_fid as cell from public.erp_rows x
              where x.table_id = v_tbl.id and x.deleted_at is null and x.cells ? v_fid
              order by x.created_at, x.id loop
      v_new := private.erp_convert_cell(v_f.type, p_type, r.cell, v_f.config, v_dec, v_map);
      if v_new = 'null'::jsonb then
        v_bad := v_bad + 1;
        if v_bad <= 50 then v_fail := v_fail || jsonb_build_array(jsonb_build_object('row_id', r.id, 'value', r.cell,
          'name', private.erp_row_title(r.id), 'reason', v_reason)); end if;
      else
        v_good := v_good + 1;
        if v_new is distinct from r.cell then
          v_changes := v_changes || jsonb_build_array(jsonb_build_object('id', r.id, 'o', r.cell, 'n', v_new));
        end if;
      end if;
    end loop;

    if coalesce(p_dry_run, false) then
      return jsonb_build_object('convertible', v_good, 'failing_count', v_bad, 'failing', v_fail);
    end if;
    if v_bad > 0 then perform private.erp_invalid('convert_failed', p_field, v_bad); end if;

    -- apply
    update public.erp_fields set type = p_type, config = v_cfg, updated_at = now(), updated_by = auth.uid()
      where id = p_field;
    update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
      where id = v_tbl.id returning schema_version into v_ver;
    perform private.erp_log('field', p_field, v_tbl.id, null, p_field, 'type', v_ver,
      jsonb_build_object('type', v_f.type, 'config', v_f.config), jsonb_build_object('type', p_type, 'config', v_cfg), null);
    for e in select x from jsonb_array_elements(v_changes) x loop
      update public.erp_rows set cells = cells || jsonb_build_object(v_fid, e -> 'n'), version = version + 1
        where id = (e ->> 'id')::uuid returning version into v_rv;
      perform private.erp_log('row', (e ->> 'id')::uuid, v_tbl.id, (e ->> 'id')::uuid, p_field, 'update', v_rv,
        e -> 'o', e -> 'n', null);
    end loop;
    if v_f.type = 'person' or p_type = 'person' then perform private.erp_assign_rebuild(v_tbl.id); end if;
    return private.erp_field_json(p_field);
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;
