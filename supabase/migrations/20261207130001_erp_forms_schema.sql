-- ERP tables engine (FR-102 g) Task 2: access level 'form', erp_forms, form building and reads.
-- Forward-only. Writes through a form (submit) come with the next migration.

-- ================================================================ levels, history column
alter table public.erp_table_access drop constraint erp_table_access_level_check,
  add constraint erp_table_access_level_check check (level in ('view', 'form', 'edit'));
alter table public.erp_changes drop constraint erp_changes_entity_check,
  add constraint erp_changes_entity_check check (entity = any (array['module', 'table', 'field', 'row', 'currency', 'access', 'form']));
alter table public.erp_changes add column form_id uuid;

-- ================================================================ forms
create table public.erp_forms (
  id uuid primary key,
  company_id uuid not null references public.companies(id),
  table_id uuid not null references public.erp_tables(id),
  kind text not null check (kind in ('create', 'update')),
  name_fa text not null check (char_length(name_fa) between 1 and 80),
  name_en text check (name_en is null or char_length(name_en) between 1 and 80),
  intro_fa text check (intro_fa is null or char_length(intro_fa) <= 2000),
  intro_en text check (intro_en is null or char_length(intro_en) <= 2000),
  items jsonb not null default '[]'::jsonb check (jsonb_typeof(items) = 'array'),
  version integer not null default 1,
  position integer not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(), created_by uuid,
  updated_at timestamptz not null default now(), updated_by uuid);
create index erp_forms_table_idx on public.erp_forms (table_id, position) where active;
alter table public.erp_forms enable row level security;
revoke all on public.erp_forms from public, anon, authenticated;

-- ================================================================ erp_can: view < form < edit
create or replace function private.erp_can(p_table uuid, p_level text) returns boolean
language plpgsql stable security definer set search_path to '' as $$
declare v_uid uuid := auth.uid(); v_co uuid; v_retired timestamptz; v_mretired timestamptz; v_rank int;
begin
  if v_uid is null or p_level is null or p_level not in ('view', 'form', 'edit') then return false; end if;
  v_rank := case p_level when 'edit' then 3 when 'form' then 2 else 1 end;
  v_co := private.erp_company();
  if v_co is null then return false; end if;
  select t.retired_at, m.retired_at into v_retired, v_mretired
    from public.erp_tables t join public.erp_modules m on m.id = t.module_id
   where t.id = p_table and t.company_id = v_co;
  if not found then return false; end if;
  if private.erp_can_build() then return true; end if;
  if private.is_test_account(v_uid) or v_retired is not null or v_mretired is not null then return false; end if;
  return private.has_perm(v_uid, 'erp', 'read')
    and exists (select 1 from public.erp_table_access a
                  join public.user_roles ur on ur.role_id = a.role_id
                 where a.table_id = p_table and ur.user_id = v_uid
                   and (case a.level when 'edit' then 3 when 'form' then 2 else 1 end) >= v_rank);
end; $$;

-- ================================================================ erp_log: form attribution
create or replace function private.erp_log(p_entity text, p_entity_id uuid, p_table uuid, p_row uuid, p_field uuid,
    p_op text, p_row_version integer, p_old jsonb, p_new jsonb, p_client_op uuid) returns void
language sql security definer set search_path to '' as $$
  insert into public.erp_changes(id, company_id, actor, client_op, entity, entity_id, table_id, row_id, field_id,
      op, row_version, old, new, form_id)
  values (gen_random_uuid(), private.erp_company(), auth.uid(), p_client_op, p_entity, p_entity_id, p_table,
      p_row, p_field, p_op, p_row_version, p_old, p_new,
      nullif(current_setting('erp.form_id', true), '')::uuid);
$$;

-- ================================================================ access
create or replace function public.app_erp_set_access(p_table uuid, p_rows jsonb) returns void
language plpgsql security definer set search_path to '' as $$
declare v_co uuid := private.erp_company(); v_old jsonb; v_new jsonb; r jsonb; v_role uuid; v_seen uuid[] := '{}';
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  perform 1 from public.erp_tables where id = p_table and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then perform private.erp_invalid('bad_value'); end if;
  begin
    for r in select x from jsonb_array_elements(p_rows) x loop
      if jsonb_typeof(r) <> 'object' or r->>'level' not in ('view','form','edit') then perform private.erp_invalid('bad_value'); end if;
      v_role := (r->>'role_id')::uuid;
      if v_role = any(v_seen) or not exists (select 1 from public.roles where id = v_role and company_id = v_co) then
        perform private.erp_invalid('bad_value'); end if;
      v_seen := v_seen || v_role;
    end loop;
    select coalesce(jsonb_agg(jsonb_build_object('role_id', role_id, 'level', level) order by role_id), '[]')
      into v_old from public.erp_table_access where table_id = p_table;
    delete from public.erp_table_access where table_id = p_table and not (role_id = any(v_seen));
    insert into public.erp_table_access(table_id, role_id, level)
      select p_table, (x->>'role_id')::uuid, x->>'level' from jsonb_array_elements(p_rows) x
      on conflict (table_id, role_id) do update set level = excluded.level;
    select coalesce(jsonb_agg(jsonb_build_object('role_id', role_id, 'level', level) order by role_id), '[]')
      into v_new from public.erp_table_access where table_id = p_table;
    if v_new is distinct from v_old then
      perform private.erp_log('access', p_table, p_table, null, null, 'update', null, v_old, v_new, null);
    end if;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

create or replace function public.app_erp_bootstrap() returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_co uuid := private.erp_company(); v_build boolean; v_mods jsonb; v_tabs jsonb; v_cur jsonb; v_forms jsonb;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_build := private.erp_can_build();
  select coalesce(jsonb_agg(t.j order by t.position, t.created_at, t.id), '[]'::jsonb) into v_tabs
    from (select x.id, x.position, x.created_at,
                 private.erp_table_json(x.id)
                   || jsonb_build_object('access', case when private.erp_can(x.id, 'edit') then 'edit'
                                                        when private.erp_can(x.id, 'form') then 'form' else 'view' end) as j
            from public.erp_tables x
           where x.company_id = v_co and private.erp_can(x.id, 'view')) t;
  select coalesce(jsonb_agg(private.erp_module_json(m.id) order by m.position, m.created_at, m.id), '[]'::jsonb) into v_mods
    from public.erp_modules m
   where m.company_id = v_co
     and (v_build or (m.retired_at is null
                      and exists (select 1 from jsonb_array_elements(v_tabs) e where e->>'module_id' = m.id::text)));
  select coalesce(jsonb_agg(private.erp_currency_json(c.id) order by c.position, c.iso_code, c.id), '[]'::jsonb) into v_cur
    from public.erp_currencies c where c.company_id = v_co;
  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'table_id', f.table_id, 'kind', f.kind, 'name_fa', f.name_fa,
           'name_en', f.name_en, 'position', f.position, 'active', f.active)
         order by f.table_id, f.position, f.created_at, f.id), '[]'::jsonb) into v_forms
    from public.erp_forms f
   where f.company_id = v_co and (v_build or (f.active and private.erp_can(f.table_id, 'form')));
  return jsonb_build_object('caps', jsonb_build_object('build', v_build), 'me', auth.uid(),
    'modules', v_mods, 'tables', v_tabs, 'currencies', v_cur, 'forms', v_forms);
end; $$;

create or replace function public.app_erp_table(p_table uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare
  v_build boolean; v_prefs jsonb; v_fields jsonb;
  v_def jsonb := '{"sort":[],"filter":{"mode":"and","conds":[]},"hidden":[],"widths":{}}'::jsonb;
begin
  if not private.erp_can(p_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_build := private.erp_can_build();
  select coalesce(jsonb_agg(case when f.active or v_build then private.erp_field_json(f.id)
                                 else jsonb_build_object('id', f.id, 'name_fa', f.name_fa, 'name_en', f.name_en,
                                        'type', f.type, 'active', false) end
                            order by f.position, f.created_at, f.id), '[]'::jsonb) into v_fields
    from public.erp_fields f where f.table_id = p_table;
  select v_def || g.prefs into v_prefs from public.erp_grid_prefs g where g.user_id = auth.uid() and g.table_id = p_table;
  return private.erp_table_json(p_table)
    || jsonb_build_object('access', case when private.erp_can(p_table, 'edit') then 'edit'
                                         when private.erp_can(p_table, 'form') then 'form' else 'view' end,
         'fields', v_fields, 'prefs', private.erp_prefs_clean(p_table, coalesce(v_prefs, v_def)), 'build', v_build,
         'linked', private.erp_linked_defs(p_table));
end; $$;

-- ================================================================ form JSON and item validation
create function private.erp_form_json(p_id uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('id', f.id, 'table_id', f.table_id, 'kind', f.kind, 'name_fa', f.name_fa,
    'name_en', f.name_en, 'intro_fa', f.intro_fa, 'intro_en', f.intro_en, 'items', f.items, 'version', f.version,
    'position', f.position, 'active', f.active, 'created_at', f.created_at, 'created_by', f.created_by,
    'updated_at', f.updated_at, 'updated_by', f.updated_by)
    from public.erp_forms f where f.id = p_id;
$$;

create function private.erp_form_items(p_table uuid, p_items jsonb) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare
  it jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb; v_fid uuid; v_f public.erp_fields; v_seen uuid[] := '{}';
  v_hseen text[] := '{}'; v_k text; v_s text; v_t text; v_id text;
begin
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) > 200 then
    perform private.erp_invalid('bad_item'); end if;
  for it in select x from jsonb_array_elements(p_items) x loop
    if jsonb_typeof(it) is distinct from 'object' then perform private.erp_invalid('bad_item'); end if;
    v_t := case when jsonb_typeof(it -> 't') = 'string' then it ->> 't' end;
    if v_t = 'field' then
      v_fid := null;
      if jsonb_typeof(it -> 'field_id') = 'string' then
        begin v_fid := (it ->> 'field_id')::uuid;
        exception when invalid_text_representation then perform private.erp_invalid('bad_item'); end;
      end if;
      if v_fid is null then perform private.erp_invalid('bad_item'); end if;
      select * into v_f from public.erp_fields f where f.id = v_fid and f.table_id = p_table;
      if not found or v_fid = any(v_seen) then perform private.erp_invalid('bad_item', v_fid); end if;
      v_seen := v_seen || v_fid;
      v_n := jsonb_build_object('t', 'field', 'field_id', v_fid);
      foreach v_k in array array['label_fa', 'label_en', 'help_fa', 'help_en'] loop
        if it ? v_k and jsonb_typeof(it -> v_k) <> 'null' then
          if jsonb_typeof(it -> v_k) <> 'string' then perform private.erp_invalid('bad_item', v_fid); end if;
          v_s := btrim(it ->> v_k);
          if char_length(v_s) > (case when v_k like 'label%' then 80 else 500 end) then
            perform private.erp_invalid('bad_item', v_fid); end if;
          if v_s <> '' then v_n := v_n || jsonb_build_object(v_k, v_s); end if;
        end if;
      end loop;
      if it ? 'required' and jsonb_typeof(it -> 'required') not in ('boolean', 'null') then
        perform private.erp_invalid('bad_item', v_fid); end if;
      if coalesce((it ->> 'required')::boolean, false)
         and (v_f.type in ('lookup', 'rollup', 'auto_number') or coalesce(v_f.config ->> 'assign', 'false') = 'true') then
        perform private.erp_invalid('bad_item', v_fid); end if;
      v_n := v_n || jsonb_build_object('required', coalesce((it ->> 'required')::boolean, false));
    elsif v_t = 'heading' then
      if jsonb_typeof(it -> 'id') is distinct from 'string' or (it ->> 'id') !~ '^[A-Za-z0-9_-]{1,40}$'
         or (it ->> 'id') = any(v_hseen) then perform private.erp_invalid('bad_item'); end if;
      v_id := it ->> 'id';
      v_hseen := v_hseen || v_id;
      if jsonb_typeof(it -> 'text_fa') is distinct from 'string' then perform private.erp_invalid('bad_item'); end if;
      v_s := btrim(it ->> 'text_fa');
      if char_length(v_s) not between 1 and 80 then perform private.erp_invalid('bad_item'); end if;
      v_n := jsonb_build_object('t', 'heading', 'id', v_id, 'text_fa', v_s);
      if it ? 'text_en' and jsonb_typeof(it -> 'text_en') <> 'null' then
        if jsonb_typeof(it -> 'text_en') <> 'string' then perform private.erp_invalid('bad_item'); end if;
        v_s := btrim(it ->> 'text_en');
        if char_length(v_s) > 80 then perform private.erp_invalid('bad_item'); end if;
        if v_s <> '' then v_n := v_n || jsonb_build_object('text_en', v_s); end if;
      end if;
    else
      perform private.erp_invalid('bad_item');
    end if;
    v_out := v_out || jsonb_build_array(v_n);
  end loop;
  return v_out;
end; $$;

-- ================================================================ building
create function public.app_erp_save_form(p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_id uuid; v_old public.erp_forms; v_exists boolean;
  v_tid uuid; v_tbl public.erp_tables; v_fa text; v_en text; v_ifa text; v_ien text; v_kind text; v_items jsonb;
  v_pos int; v_ver int; v_oldj jsonb; v_new jsonb; v_content boolean;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
    -- lock order: the form row, then its table row
    select * into v_old from public.erp_forms where id = v_id for update;
    v_exists := found;
    if v_exists and v_old.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
    if v_exists then
      if p ? 'table_id' and nullif(p->>'table_id', '')::uuid is distinct from v_old.table_id then
        perform private.erp_invalid('bad_value'); end if;
      v_tid := v_old.table_id;
    else
      v_tid := nullif(p->>'table_id', '')::uuid;
    end if;
    select * into v_tbl from public.erp_tables where id = v_tid and company_id = v_co for update;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    v_kind := case when p ? 'kind' then p->>'kind' else v_old.kind end;
    if v_kind is null or v_kind not in ('create', 'update') then perform private.erp_invalid('bad_value'); end if;
    v_fa := case when p ? 'name_fa' then btrim(coalesce(p->>'name_fa', '')) else coalesce(v_old.name_fa, '') end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    v_ifa := case when p ? 'intro_fa' then nullif(btrim(coalesce(p->>'intro_fa', '')), '') else v_old.intro_fa end;
    v_ien := case when p ? 'intro_en' then nullif(btrim(coalesce(p->>'intro_en', '')), '') else v_old.intro_en end;
    if char_length(v_fa) = 0 then perform private.erp_invalid('name_required'); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80
       or char_length(coalesce(v_ifa, '')) > 2000 or char_length(coalesce(v_ien, '')) > 2000 then
      perform private.erp_invalid('too_long'); end if;
    if not v_exists or v_old.active then
      if exists (select 1 from public.erp_forms o
                  where o.table_id = v_tid and o.active and o.id <> v_id
                    and (private.erp_name_key(o.name_fa) = any(array_remove(array[private.erp_name_key(v_fa), private.erp_name_key(v_en)], ''))
                         or private.erp_name_key(o.name_en) = any(array_remove(array[private.erp_name_key(v_fa), private.erp_name_key(v_en)], '')))) then
        perform private.erp_invalid('name_taken'); end if;
    end if;
    v_items := case when p ? 'items' then private.erp_form_items(v_tid, p->'items')
                    when v_exists then v_old.items else '[]'::jsonb end;
    if v_exists then
      v_pos := case when nullif(p->>'position', '') is not null then (p->>'position')::int else v_old.position end;
      v_content := (v_kind, v_fa, v_en, v_ifa, v_ien, v_items)
        is distinct from (v_old.kind, v_old.name_fa, v_old.name_en, v_old.intro_fa, v_old.intro_en, v_old.items);
      v_oldj := private.erp_form_json(v_id);
      if not v_content and v_pos = v_old.position then
        perform private.erp_op_put(v_op, 'save_form', v_oldj);
        return v_oldj;
      end if;
      v_ver := v_old.version + case when v_content then 1 else 0 end;
      update public.erp_forms set kind = v_kind, name_fa = v_fa, name_en = v_en, intro_fa = v_ifa, intro_en = v_ien,
        items = v_items, position = v_pos, version = v_ver, updated_at = now(), updated_by = auth.uid()
       where id = v_id;
    else
      if (select count(*) from public.erp_forms where table_id = v_tid) >= 50 then
        perform private.erp_invalid('too_many_forms'); end if;
      v_pos := (select coalesce(max(position), -1) + 1 from public.erp_forms where table_id = v_tid);
      v_ver := 1;
      insert into public.erp_forms(id, company_id, table_id, kind, name_fa, name_en, intro_fa, intro_en, items,
          version, position, created_by, updated_by)
        values (v_id, v_co, v_tid, v_kind, v_fa, v_en, v_ifa, v_ien, v_items, 1, v_pos, auth.uid(), auth.uid());
    end if;
    v_new := private.erp_form_json(v_id);
    perform private.erp_log('form', v_id, v_tid, null, null, case when v_exists then 'update' else 'create' end,
      v_ver, v_oldj, v_new, v_op);
    perform private.erp_op_put(v_op, 'save_form', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

create function public.app_erp_retire_form(p_id uuid, p_active boolean) returns void
language plpgsql security definer set search_path to '' as $$
declare v_co uuid := private.erp_company(); v_f public.erp_forms; v_oldj jsonb; v_ver int;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p_active is null then perform private.erp_invalid('bad_value'); end if;
  select * into v_f from public.erp_forms where id = p_id for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_f.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  perform 1 from public.erp_tables where id = v_f.table_id for update;
  if v_f.active = p_active then return; end if;
  if p_active and exists (select 1 from public.erp_forms o
       where o.table_id = v_f.table_id and o.active and o.id <> p_id
         and (private.erp_name_key(o.name_fa) = any(array_remove(array[private.erp_name_key(v_f.name_fa), private.erp_name_key(v_f.name_en)], ''))
              or private.erp_name_key(o.name_en) = any(array_remove(array[private.erp_name_key(v_f.name_fa), private.erp_name_key(v_f.name_en)], ''))))
  then perform private.erp_invalid('name_taken'); end if;
  v_oldj := private.erp_form_json(p_id);
  update public.erp_forms set active = p_active, version = version + 1, updated_at = now(), updated_by = auth.uid()
   where id = p_id returning version into v_ver;
  perform private.erp_log('form', p_id, v_f.table_id, null, null, case when p_active then 'restore' else 'retire' end,
    v_ver, v_oldj, private.erp_form_json(p_id), null);
end; $$;

-- ================================================================ reads
create function public.app_erp_forms(p_table uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_co uuid := private.erp_company(); v_admin boolean;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_admin := private.erp_can_build();
  if not v_admin and not private.erp_can(p_table, 'form') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if not exists (select 1 from public.erp_tables t where t.id = p_table and t.company_id = v_co) then
    raise exception 'erp: not found' using errcode = 'P0002'; end if;
  return coalesce((select jsonb_agg(private.erp_form_json(f.id) order by f.position, f.created_at, f.id)
                     from public.erp_forms f
                    where f.table_id = p_table and f.company_id = v_co and (v_admin or f.active)), '[]'::jsonb);
end; $$;

create function public.app_erp_form(p_form uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_forms; v_t public.erp_tables; v_admin boolean; v_fields jsonb;
  v_tt uuid[]; v_ids uuid[];
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_forms f where f.id = p_form and f.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  v_admin := private.erp_can_build();
  if not v_admin and not (v_f.active and private.erp_can(v_f.table_id, 'form')) then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_t from public.erp_tables t where t.id = v_f.table_id;
  select coalesce(array_agg((e ->> 'field_id')::uuid), '{}') into v_ids
    from jsonb_array_elements(v_f.items) e where e ->> 't' = 'field';
  select coalesce(jsonb_agg(private.erp_field_json(x.id) order by x.position, x.created_at, x.id), '[]'::jsonb) into v_fields
    from public.erp_fields x
   where x.table_id = v_t.id and (v_admin or (x.active and (x.id = any(v_ids) or x.id = v_t.primary_field_id)));
  -- tables the form's link / lookup / rollup items reach
  select coalesce(array_agg(distinct tt), '{}') into v_tt from (
    select (x.config ->> 'target_table_id')::uuid as tt
      from public.erp_fields x where x.id = any(v_ids) and x.type = 'link'
    union
    select (l.config ->> 'target_table_id')::uuid
      from public.erp_fields x join public.erp_fields l on l.id::text = x.config ->> 'link_field_id'
     where x.id = any(v_ids) and x.type in ('lookup', 'rollup')) s where tt is not null;
  return private.erp_form_json(p_form) || jsonb_build_object(
    'table', jsonb_build_object('id', v_t.id, 'name_fa', v_t.name_fa, 'name_en', v_t.name_en,
      'schema_version', v_t.schema_version,
      'access', case when private.erp_can(v_t.id, 'edit') then 'edit' when private.erp_can(v_t.id, 'form') then 'form' else 'view' end,
      'primary_field_id', v_t.primary_field_id),
    'fields', v_fields,
    'linked', coalesce((select jsonb_object_agg(k.key, k.value) from jsonb_each(private.erp_linked_defs(v_t.id)) k
                         where v_admin or k.key::uuid = any(v_tt)), '{}'::jsonb));
end; $$;

-- ================================================================ grants
revoke all on function private.erp_form_json(uuid), private.erp_form_items(uuid, jsonb)
  from public, anon, authenticated;
revoke all on function public.app_erp_save_form(jsonb), public.app_erp_retire_form(uuid, boolean),
  public.app_erp_forms(uuid), public.app_erp_form(uuid) from public, anon;
grant execute on function public.app_erp_save_form(jsonb), public.app_erp_retire_form(uuid, boolean),
  public.app_erp_forms(uuid), public.app_erp_form(uuid) to authenticated;
