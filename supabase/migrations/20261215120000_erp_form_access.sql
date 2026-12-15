-- ERP automations (FR-105) Task 1: who can use a form (spec §7).
-- Adds erp_forms.restricted + erp_form_access, private.erp_can_form, app_erp_set_form_access, and routes every
-- form-level 'form' access check through erp_can_form. Additive: a form stays open to everyone with Form access
-- until a builder limits it.

alter table public.erp_forms add column restricted boolean not null default false;

create table public.erp_form_access (
  form_id uuid not null references public.erp_forms (id) on delete cascade,
  role_id uuid not null references public.roles (id) on delete cascade,
  primary key (form_id, role_id));
alter table public.erp_form_access enable row level security;
revoke all on public.erp_form_access from public, anon, authenticated;

-- true for builders and Edit holders; otherwise Form access on the form's table and, when the form is limited,
-- one of the caller's roles on its list. Does not look at `active`: callers keep their own checks.
create function private.erp_can_form(p_form uuid) returns boolean
language plpgsql stable security definer set search_path to '' as $$
declare v_f public.erp_forms;
begin
  select * into v_f from public.erp_forms f where f.id = p_form;
  if not found then return false; end if;
  if private.erp_can_build() or private.erp_can(v_f.table_id, 'edit') then return true; end if;
  if not private.erp_can(v_f.table_id, 'form') then return false; end if;
  return not v_f.restricted
    or exists (select 1 from public.erp_form_access a
                 join public.user_roles ur on ur.role_id = a.role_id
                where a.form_id = p_form and ur.user_id = auth.uid());
end; $$;
revoke all on function private.erp_can_form(uuid) from public, anon, authenticated;

create or replace function private.erp_form_json(p_id uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('id', f.id, 'table_id', f.table_id, 'kind', f.kind, 'name_fa', f.name_fa,
    'name_en', f.name_en, 'intro_fa', f.intro_fa, 'intro_en', f.intro_en, 'items', f.items, 'version', f.version,
    'position', f.position, 'active', f.active, 'created_at', f.created_at, 'created_by', f.created_by,
    'updated_at', f.updated_at, 'updated_by', f.updated_by,
    'access', jsonb_build_object('restricted', f.restricted,
      'roles', coalesce((select jsonb_agg(a.role_id order by a.role_id) from public.erp_form_access a
                          where a.form_id = f.id), '[]'::jsonb)))
    from public.erp_forms f where f.id = p_id;
$$;

-- builder only; locks the form row (a submit locks form, then tables), not the table; version unchanged.
create function public.app_erp_set_form_access(p_form uuid, p_restricted boolean, p_roles uuid[]) returns void
language plpgsql security definer set search_path to '' as $$
declare v_co uuid := private.erp_company(); v_f public.erp_forms; v_old jsonb; v_new jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_forms where id = p_form for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_f.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p_restricted is null or p_roles is null
     or cardinality(p_roles) <> (select count(distinct x) from unnest(p_roles) as x)
     or exists (select 1 from unnest(p_roles) as v(rid)
                 where not exists (select 1 from public.roles r where r.id = v.rid and r.company_id = v_co)) then
    perform private.erp_invalid('bad_value'); end if;
  v_old := (private.erp_form_json(p_form)) -> 'access';
  update public.erp_forms set restricted = p_restricted where id = p_form;
  delete from public.erp_form_access where form_id = p_form and not (role_id = any(p_roles));
  insert into public.erp_form_access(form_id, role_id) select p_form, x from unnest(p_roles) as x
    on conflict do nothing;
  v_new := (private.erp_form_json(p_form)) -> 'access';
  if v_new is distinct from v_old then
    perform private.erp_log('access', p_form, v_f.table_id, null, null, 'update', null, v_old, v_new, null);
  end if;
end; $$;
revoke all on function public.app_erp_set_form_access(uuid, boolean, uuid[]) from public, anon;
grant execute on function public.app_erp_set_form_access(uuid, boolean, uuid[]) to authenticated;

create or replace function private.erp_form_read(p_form uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_forms; v_t public.erp_tables; v_admin boolean; v_fields jsonb;
  v_tt uuid[]; v_ids uuid[];
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_forms f where f.id = p_form and f.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  v_admin := private.erp_can_build();
  if not v_admin and not (v_f.active and private.erp_can_form(v_f.id)) then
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
  return (case when v_admin then private.erp_form_json(p_form) else private.erp_form_json(p_form) - 'access' end)
    || jsonb_build_object(
    'table', jsonb_build_object('id', v_t.id, 'name_fa', v_t.name_fa, 'name_en', v_t.name_en,
      'schema_version', v_t.schema_version,
      'access', case when private.erp_can(v_t.id, 'edit') then 'edit' when private.erp_can(v_t.id, 'form') then 'form' else 'view' end,
      'primary_field_id', v_t.primary_field_id),
    'fields', v_fields,
    'linked', coalesce((select jsonb_object_agg(k.key, k.value) from jsonb_each(private.erp_linked_defs(v_t.id)) k
                         where v_admin or k.key::uuid = any(v_tt)), '{}'::jsonb));
end; $$;

create or replace function public.app_erp_bootstrap() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
   where f.company_id = v_co and (v_build or (f.active and private.erp_can_form(f.id)));
  return jsonb_build_object('caps', jsonb_build_object('build', v_build), 'me', auth.uid(),
    'modules', v_mods, 'tables', v_tabs, 'currencies', v_cur, 'forms', v_forms,
    'places', case when exists (select 1 from public.erp_fields f where f.company_id = v_co and f.type in ('province', 'city'))
                   then private.erp_places(v_co) else null end);
end; $$;

create or replace function public.app_erp_form(p_form uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_out jsonb := private.erp_form_read(p_form); v_f public.erp_forms; v_subs jsonb := '{}'::jsonb;
  r record; v_child jsonb;
begin
  select * into v_f from public.erp_forms f where f.id = p_form;
  for r in
    select (it ->> 'new_form')::uuid as cid, array_agg((fl.config ->> 'reverse_field_id')::uuid) as rev
      from jsonb_array_elements(v_f.items) it
      join public.erp_fields fl on fl.id = (it ->> 'field_id')::uuid
     where it ->> 't' = 'field' and it ? 'new_form' and fl.table_id = v_f.table_id and fl.type = 'link' and fl.active
     group by 1
  loop
    if exists (select 1 from public.erp_forms cf
                 join public.erp_tables t on t.id = cf.table_id
                where cf.id = r.cid and cf.company_id = v_f.company_id and cf.active and cf.kind = 'create'
                  and t.retired_at is null
                  and not exists (select 1 from public.erp_modules m where m.id = t.module_id and m.retired_at is not null)
                  and cf.table_id in (select (fl.config ->> 'target_table_id')::uuid from public.erp_fields fl
                                       where fl.table_id = v_f.table_id and fl.type = 'link' and fl.active
                                         and fl.id in (select (i2 ->> 'field_id')::uuid
                                                         from jsonb_array_elements(v_f.items) i2
                                                        where i2 ->> 't' = 'field' and i2 ->> 'new_form' = r.cid::text))
                  and private.erp_can_form(cf.id)) then
      v_child := private.erp_form_read(r.cid);
      v_child := v_child || jsonb_build_object('items', coalesce((
        select jsonb_agg(i - 'new_form' order by o)
          from jsonb_array_elements(v_child -> 'items') with ordinality t(i, o)
         where (i ->> 'field_id') is null or (i ->> 'field_id')::uuid <> all(r.rev)), '[]'::jsonb));
      v_subs := v_subs || jsonb_build_object(r.cid::text, v_child);
    end if;
  end loop;
  return v_out || jsonb_build_object('subforms', v_subs);
end; $$;

create or replace function public.app_erp_form_rows(p_form uuid, p_search text DEFAULT ''::text, p_offset integer DEFAULT 0, p_limit integer DEFAULT 20) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_forms; v_t public.erp_tables; v_key text; v_pk text; v_all boolean;
  v_rows jsonb; v_total int;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_forms f where f.id = p_form and f.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can_build() and not (v_f.active and private.erp_can_form(v_f.id)) then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if v_f.kind <> 'update' or char_length(coalesce(p_search, '')) > 200 or p_offset is null or p_offset < 0
     or p_limit is null or p_limit not between 1 and 50 then
    perform private.erp_invalid('bad_value'); end if;
  select * into v_t from public.erp_tables t where t.id = v_f.table_id;
  v_pk := v_t.primary_field_id::text;
  v_key := private.erp_name_key(coalesce(p_search, ''));
  v_all := private.erp_can(v_f.table_id, 'edit');
  with m as (
    select r.id, r.cells -> v_pk as p, r.auto_no, r.updated_at
      from public.erp_rows r
     where r.table_id = v_f.table_id and r.company_id = v_co and r.deleted_at is null
       and (v_all or private.erp_row_mine(r.id, auth.uid()))
       and (v_key = '' or strpos(private.erp_name_key(coalesce(r.cells ->> v_pk, '')), v_key) > 0
            or strpos(coalesce(r.auto_no::text, ''), v_key) > 0))
  select (select count(*) from m),
         coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'p', q.p, 'auto_no', q.auto_no, 'updated_at', q.updated_at)
                                    order by q.updated_at desc, q.id)
                     from (select * from m order by updated_at desc, id offset p_offset limit p_limit) q), '[]'::jsonb)
    into v_total, v_rows;
  return jsonb_build_object('rows', v_rows, 'total', v_total);
end; $$;

create or replace function public.app_erp_forms(p_table uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_admin boolean;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_admin := private.erp_can_build();
  if not v_admin and not private.erp_can(p_table, 'form') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if not exists (select 1 from public.erp_tables t where t.id = p_table and t.company_id = v_co) then
    raise exception 'erp: not found' using errcode = 'P0002'; end if;
  return coalesce((select jsonb_agg(case when v_admin then private.erp_form_json(f.id) else private.erp_form_json(f.id) - 'access' end
                                     order by f.position, f.created_at, f.id)
                     from public.erp_forms f
                    where f.table_id = p_table and f.company_id = v_co and (v_admin or (f.active and private.erp_can_form(f.id)))),
                  '[]'::jsonb);
end; $$;

create or replace function public.app_erp_submit_form(p_form uuid, p_form_version integer, p_schema_version integer, p_cells jsonb, p_row uuid DEFAULT NULL::uuid, p_base_version integer DEFAULT NULL::integer, p_client_op uuid DEFAULT NULL::uuid, p_new jsonb DEFAULT NULL::jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_co uuid := private.erp_company(); v_f public.erp_forms; v_t public.erp_tables;
  v_out jsonb; v_id uuid; v_miss text[]; v_edit boolean; v_cells jsonb;
  v_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_new jsonb; v_n int := 0; v_i int; v_e jsonb; v_x text;
  v_nid uuid[] := '{}'; v_nfield uuid[] := '{}'; v_nform uuid[] := '{}'; v_ntab uuid[] := '{}'; v_ncells jsonb[] := '{}';
  v_cf public.erp_forms; v_ct public.erp_tables; v_pf public.erp_fields; v_c jsonb; v_cid uuid; v_cfld public.erp_fields;
  v_key text; v_state text; v_msg text; v_det text; v_upd uuid[]; v_shr uuid[]; v_tid uuid;
  v_cnt int; v_ckey text; v_cpart text; v_rows jsonb := '[]'::jsonb; v_r public.erp_rows;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_forms f where f.id = p_form and f.company_id = v_co for share;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can_form(p_form) then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  select * into v_t from public.erp_tables t where t.id = v_f.table_id;
  if not v_f.active or v_t.retired_at is not null
     or exists (select 1 from public.erp_modules m where m.id = v_t.module_id and m.retired_at is not null) then
    perform private.erp_invalid('retired'); end if;
  if p_form_version is distinct from v_f.version then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"form","conflicts":[]}'; end if;
  v_edit := private.erp_can(v_f.table_id, 'edit');
  v_cells := private.erp_form_cells(v_f, p_cells, v_edit);

  -- 2. parse p_new
  v_new := coalesce(p_new, '[]'::jsonb);
  if jsonb_typeof(v_new) = 'null' then v_new := '[]'::jsonb; end if;
  if jsonb_typeof(v_new) <> 'array' then perform private.erp_invalid('bad_value'); end if;
  v_n := jsonb_array_length(v_new);
  if v_n > 20 then perform private.erp_invalid('too_many_new'); end if;
  for v_i in 1..v_n loop
    v_e := v_new -> (v_i - 1);
    if jsonb_typeof(v_e) <> 'object' or (select count(*) from jsonb_object_keys(v_e)) <> 5
       or not (v_e ?& array['id', 'form', 'form_version', 'field', 'cells']) then
      perform private.erp_invalid('bad_value'); end if;
    if jsonb_typeof(v_e -> 'id') <> 'string' or jsonb_typeof(v_e -> 'form') <> 'string'
       or jsonb_typeof(v_e -> 'field') <> 'string' or jsonb_typeof(v_e -> 'form_version') <> 'number'
       or jsonb_typeof(v_e -> 'cells') <> 'object'
       or lower(v_e ->> 'id') !~ v_re or lower(v_e ->> 'form') !~ v_re or lower(v_e ->> 'field') !~ v_re then
      perform private.erp_invalid('bad_value'); end if;
    v_cid := lower(v_e ->> 'id')::uuid;
    if v_cid = any(v_nid) or v_cid is not distinct from p_row then
      perform private.erp_invalid_row('bad_value', null, v_cid); end if;
    v_nid := v_nid || v_cid;
    v_nfield := v_nfield || lower(v_e ->> 'field')::uuid;
    v_nform := v_nform || lower(v_e ->> 'form')::uuid;
  end loop;

  -- 3. per new row: its checks (errors carry new_row)
  for v_i in 1..v_n loop
    v_e := v_new -> (v_i - 1);
    begin
      select * into v_pf from public.erp_fields x where x.id = v_nfield[v_i] and x.table_id = v_f.table_id
        and x.type = 'link' and x.active;
      if not found or not exists (select 1 from jsonb_array_elements(v_f.items) it
            where it ->> 't' = 'field' and it ->> 'field_id' = v_nfield[v_i]::text and it ->> 'new_form' = v_nform[v_i]::text) then
        perform private.erp_invalid('bad_value', v_nfield[v_i]); end if;
      select * into v_cf from public.erp_forms g where g.id = v_nform[v_i] and g.company_id = v_co for share;
      if not found or not v_cf.active or v_cf.kind <> 'create'
         or v_cf.table_id is distinct from (v_pf.config ->> 'target_table_id')::uuid then
        perform private.erp_invalid('bad_value', v_nfield[v_i]); end if;
      select * into v_ct from public.erp_tables t where t.id = v_cf.table_id;
      if v_ct.retired_at is not null
         or exists (select 1 from public.erp_modules m where m.id = v_ct.module_id and m.retired_at is not null) then
        perform private.erp_invalid('bad_value', v_nfield[v_i]); end if;
      if not private.erp_can_form(v_cf.id) then raise exception 'erp: forbidden' using errcode = '42501'; end if;
      if (v_e ->> 'form_version')::numeric is distinct from v_cf.version::numeric then
        raise exception 'erp: conflict' using errcode = 'PT409',
          detail = jsonb_build_object('reason', 'form', 'conflicts', '[]'::jsonb, 'form_id', v_cf.id)::text; end if;
      if exists (select 1 from public.erp_rows r where r.id = v_nid[v_i]) then
        perform private.erp_invalid('bad_value'); end if;
      v_c := private.erp_form_cells(v_cf, v_e -> 'cells', private.erp_can(v_cf.table_id, 'edit'));
      if v_pf.config ->> 'reverse_field_id' is not null and v_c ? (v_pf.config ->> 'reverse_field_id') then
        perform private.erp_invalid('bad_value', (v_pf.config ->> 'reverse_field_id')::uuid); end if;
      for v_key in select k.key from jsonb_each(v_c) k loop
        select * into v_cfld from public.erp_fields x where x.id = v_key::uuid;
        if v_cfld.type = 'link' and exists (
             select 1 from jsonb_array_elements(case jsonb_typeof(v_c -> v_key) when 'array' then v_c -> v_key
                      when 'object' then coalesce(v_c -> v_key -> 'added', '[]'::jsonb) || coalesce(v_c -> v_key -> 'removed', '[]'::jsonb)
                      else '[]'::jsonb end) z
              where jsonb_typeof(z) = 'string' and lower(z #>> '{}') = any(array(select u::text from unnest(v_nid) u))) then
          perform private.erp_invalid('bad_value', v_cfld.id); end if;
      end loop;
      v_ntab := v_ntab || v_cf.table_id;
      v_ncells := v_ncells || v_c;
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text, v_det = pg_exception_detail;
      raise exception using errcode = v_state, message = v_msg,
        detail = private.erp_detail_add(v_det, jsonb_build_object('new_row', v_nid[v_i]));
    end;
  end loop;

  -- 4. references: each new row occurs exactly once, added / listed, under its own field
  for v_i in 1..v_n loop
    v_cnt := 0; v_ckey := null; v_cpart := null;
    for v_key, v_x in
      select c.key, x.part
        from jsonb_each(v_cells) c
        join public.erp_fields f on f.id = c.key::uuid and f.type = 'link'
        cross join lateral (
          select 'a' as part, e from jsonb_array_elements(case when jsonb_typeof(c.value) = 'array' then c.value else '[]'::jsonb end) e
          union all
          select 'added', e from jsonb_array_elements(case when jsonb_typeof(c.value) = 'object' and jsonb_typeof(c.value -> 'added') = 'array'
                                                          then c.value -> 'added' else '[]'::jsonb end) e
          union all
          select 'removed', e from jsonb_array_elements(case when jsonb_typeof(c.value) = 'object' and jsonb_typeof(c.value -> 'removed') = 'array'
                                                            then c.value -> 'removed' else '[]'::jsonb end) e) x
       where jsonb_typeof(x.e) = 'string' and lower(x.e #>> '{}') = v_nid[v_i]::text
    loop
      v_cnt := v_cnt + 1; v_ckey := v_key; v_cpart := v_x;
    end loop;
    if v_cnt <> 1 or v_cpart = 'removed' or v_ckey is distinct from v_nfield[v_i]::text then
      perform private.erp_invalid_row('bad_value', v_nfield[v_i], v_nid[v_i]); end if;
  end loop;

  -- 5. locks: parent + new rows' tables for no key update, link targets for share, one uuid order
  if v_n > 0 then
    v_upd := array[v_f.table_id] || v_ntab;
    v_shr := '{}'::uuid[];
    for v_key in select c.key from jsonb_each(v_cells) c loop
      select * into v_cfld from public.erp_fields x where x.id = v_key::uuid;
      if v_cfld.type = 'link' then v_shr := v_shr || (v_cfld.config ->> 'target_table_id')::uuid; end if;
    end loop;
    for v_i in 1..v_n loop
      for v_key in select c.key from jsonb_each(v_ncells[v_i]) c loop
        select * into v_cfld from public.erp_fields x where x.id = v_key::uuid;
        if v_cfld.type = 'link' then v_shr := v_shr || (v_cfld.config ->> 'target_table_id')::uuid; end if;
      end loop;
    end loop;
    for v_tid in select s.x from (select unnest(v_upd) as x union select unnest(v_shr)) s where s.x is not null order by s.x loop
      if v_tid = any(v_upd) then
        perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co for no key update;
      else
        perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co for share;
      end if;
    end loop;
  end if;
  -- a retry of a call that committed while this one waited for the locks gets that call's result
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;

  -- 6. create the new rows, in order, under their child forms
  for v_i in 1..v_n loop
    begin
      perform set_config('erp.form_id', v_nform[v_i]::text, true);
      perform private.erp_row_create(v_ntab[v_i], v_nid[v_i], v_ncells[v_i], null);
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text, v_det = pg_exception_detail;
      raise exception using errcode = v_state, message = v_msg,
        detail = private.erp_detail_add(v_det, jsonb_build_object('new_row', v_nid[v_i]));
    end;
  end loop;

  -- 7. the parent, exactly as before
  perform set_config('erp.form_id', p_form::text, true);
  if v_f.kind = 'create' then
    if p_base_version is not null then perform private.erp_invalid('bad_value'); end if;
    v_out := private.erp_row_create(v_f.table_id, p_row, v_cells, p_client_op);
    v_id := (v_out ->> 'id')::uuid;
  else
    if p_row is null or p_base_version is null then perform private.erp_invalid('bad_value'); end if;
    if not exists (select 1 from public.erp_rows r where r.id = p_row and r.company_id = v_co
                      and r.table_id = v_f.table_id and r.deleted_at is null) then
      raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if not v_edit and not private.erp_row_mine(p_row, auth.uid()) then
      raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_out := private.erp_row_save(p_row, p_base_version, p_schema_version, v_cells, p_client_op);
    if not v_edit and not private.erp_row_mine(p_row, auth.uid()) then
      raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_id := p_row;
  end if;

  -- 8. required: parent, then each new row
  v_miss := private.erp_form_missing(v_f, v_id);
  if v_miss is not null then perform private.erp_invalid('required', null, null, v_miss); end if;
  for v_i in 1..v_n loop
    select * into v_cf from public.erp_forms g where g.id = v_nform[v_i];
    v_miss := private.erp_form_missing(v_cf, v_nid[v_i]);
    if v_miss is not null then
      raise exception 'erp: invalid input' using errcode = '22023',
        detail = jsonb_build_object('reason', 'required', 'names', to_jsonb(v_miss), 'new_row', v_nid[v_i])::text;
    end if;
  end loop;

  -- 9. result
  for v_i in 1..v_n loop
    select * into v_r from public.erp_rows r where r.id = v_nid[v_i];
    v_rows := v_rows || jsonb_build_array(jsonb_build_object('id', v_r.id, 'table_id', v_r.table_id,
      'p', v_r.cells -> (select t.primary_field_id::text from public.erp_tables t where t.id = v_r.table_id),
      'auto_no', v_r.auto_no));
  end loop;
  v_out := v_out || jsonb_build_object('new_rows', v_rows);
  if p_client_op is not null then
    update public.erp_ops o set result = v_out
     where o.company_id = v_co and o.client_op = p_client_op and o.actor = auth.uid();
  end if;
  perform set_config('erp.form_id', '', true);
  return v_out;
end; $_$;

