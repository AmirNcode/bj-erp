-- FR-100 (2026-11-30): ERP › Sales record fields as an editable table + Excel import / export.
-- Spec docs/specs/2026-11-30-sales-record-fields-bulk-design.md (D1-D15); plan Task 1.
-- * Two permission keys: sales_fields (edit the Record fields table), sales_fields_io (import / export).
-- * private.sales_field_apply = the single-field save body + the type-in-use rule; app_sales_save_field
--   (rfp fields now need sales_fields) and the new all-or-nothing app_sales_save_fields both call it.
-- * app_sales_bootstrap: caps fields / fields_io, `used` per rfp field.
-- * app_sales_import (ledger) no longer creates record fields (D15): extra columns match an active field or are dropped.

-- ---------------------------------------------------------------- permissions (FR-55 catalog)
create or replace function private.permission_keys() returns setof text
  language sql immutable set search_path = '' as $$
  select unnest(array['people','people_create','reset_employee_password','role_manager','role_assign',
    'personal_info','personal_info_own','clearance','departments','leave_balances','leave_accrual',
    'annual_leave_borrow','special_leave','leave_requests','calendar','reports','approval_steps','approval_delegate',
    'work_settings','holidays','finance','finance_forms','travel_booking',
    'edit_leave_daily','edit_leave_hourly','edit_errand_daily','edit_errand_hourly','edit_requests_own',
    'sales','sales_prices','sales_bonds','sales_decide','sales_reports','sales_settings','sales_fields','sales_fields_io',
    'project_items','sales_customers','sales_customers_import','sales_activity']);
$$;

create or replace function private.permission_allows(p_key text, p_level text) returns boolean
  language sql immutable set search_path = '' as $$
  select case
    when p_key in ('people_create','reset_employee_password','role_manager','role_assign','leave_accrual',
      'personal_info_own','annual_leave_borrow','special_leave','approval_delegate','travel_booking',
      'edit_leave_daily','edit_leave_hourly','edit_errand_daily','edit_errand_hourly',
      'edit_requests_own','sales_decide','sales_settings','sales_fields','sales_fields_io',
      'sales_customers','sales_customers_import') then p_level = 'edit'
    when p_key in ('calendar','reports','finance','finance_forms','sales_reports','sales_activity') then p_level = 'read'
    when p_key in ('people','personal_info','clearance','departments','leave_balances',
      'leave_requests','approval_steps','work_settings','holidays',
      'sales','sales_prices','sales_bonds','project_items') then p_level in ('read','edit')
    else false end;
$$;

create or replace function private.permission_deps() returns table(key text, key_level text, needs text)
  language sql immutable set search_path = '' as $$
  values
    ('finance_forms','read','finance'),
    ('people_create','read','people'), ('reset_employee_password','read','people'),
    ('role_manager','read','people'), ('role_manager','read','leave_balances'),
    ('role_manager','read','calendar'), ('role_assign','read','people'),
    ('personal_info','read','people'), ('clearance','edit','people'),
    ('departments','read','people'), ('leave_balances','read','people'),
    ('leave_accrual','read','departments'), ('leave_requests','read','people'),
    ('approval_steps','read','people'), ('reports','read','people'),
    ('reports','read','leave_balances'), ('reports','read','leave_requests'),
    ('special_leave','read','people'), ('special_leave','read','leave_balances'),
    ('edit_leave_daily','read','leave_requests'), ('edit_leave_hourly','read','leave_requests'),
    ('edit_errand_daily','read','leave_requests'), ('edit_errand_hourly','read','leave_requests'),
    ('edit_requests_own','read','leave_requests'),
    ('sales_prices','read','sales'), ('sales_bonds','read','sales'), ('sales_decide','read','sales'),
    ('sales_reports','read','sales'), ('sales_settings','read','sales'), ('project_items','read','sales'),
    ('sales_customers','read','sales'), ('sales_customers_import','read','sales_customers'),
    ('sales_activity','read','sales'),
    ('sales_fields','read','sales'), ('sales_fields_io','read','sales_fields');
$$;

-- ---------------------------------------------------------------- grant
-- Roles that could change settings keep editing the fields table; export / import is granted to nobody.
insert into public.role_permissions (role_id, permission, level)
select rp.role_id, 'sales_fields', 'edit' from public.role_permissions rp
 where rp.permission = 'sales_settings' and rp.level = 'edit'
   and not exists (select 1 from public.role_permissions x
                    where x.role_id = rp.role_id and x.permission = 'sales_fields');

-- ---------------------------------------------------------------- helpers
-- Serialises field saves per company so two batches cannot both pass the name check. It never touches
-- sales_rfps rows, so it adds no lock-order rule.
create or replace function private.sales_field_lock(p_company uuid) returns void
  language sql security definer set search_path = '' as $$
  select pg_advisory_xact_lock(hashtext('sales-fields:' || p_company::text));
$$;

-- Does some record hold a non-empty value for this field? Soft-deleted records count on purpose: they can
-- be restored, and their value must stay readable under the field's type.
create or replace function private.sales_field_used(p_company uuid, p_key text) returns boolean
  language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.sales_rfps
                  where company_id = p_company and custom ? p_key and nullif(btrim(custom->>p_key), '') is not null);
$$;

-- One field save (today's app_sales_save_field body, without the permission check: callers check).
create or replace function private.sales_field_apply(p_company uuid, p_id uuid, p jsonb, p_via text default null)
  returns uuid
  language plpgsql security definer set search_path = '' as $$
declare v_company uuid := p_company;
  d public.sales_field_defs; v_id uuid := p_id; v_key text; v_try integer := 0;
  v_before jsonb := '{}'; v_after jsonb; v_changes jsonb;
begin
  if p_id is null then
    d.entity := p->>'entity'; d.type := coalesce(p->>'type', 'text'); d.options := '{}';
    d.show_in_list := false; d.active := true;
    if d.entity is null or d.entity not in ('rfp', 'item') then
      raise exception 'sales: invalid input' using errcode = '22023';
    end if;
  else
    select * into d from public.sales_field_defs where id = p_id and company_id = v_company for update;
    if not found then raise exception 'sales: not found' using errcode = 'P0002'; end if;
    v_before := to_jsonb(d) - array['company_id', 'id'];
  end if;
  if p ? 'label_fa' then d.label_fa := left(btrim(coalesce(p->>'label_fa', '')), 80); end if;
  if p ? 'label_en' then d.label_en := left(btrim(coalesce(p->>'label_en', '')), 80); end if;
  if p_id is null and p ? 'type' then d.type := p->>'type'; end if;
  -- FR-100: a record field's type may change until a record holds a value (item columns keep their type).
  if p_id is not null and p ? 'type' and d.entity = 'rfp' and p->>'type' is distinct from d.type then
    if private.sales_field_used(v_company, d.key) then
      raise exception 'sales: type in use' using errcode = '22023';
    end if;
    d.type := p->>'type';
  end if;
  if p ? 'options' and jsonb_typeof(p->'options') = 'array' then
    d.options := coalesce((select array_agg(left(btrim(o), 80)) from jsonb_array_elements_text(p->'options') o
                            where btrim(o) <> ''), '{}');
  end if;
  if d.type is distinct from 'select' then d.options := '{}'; end if;
  if p ? 'show_in_list' then d.show_in_list := coalesce((p->>'show_in_list')::boolean, false); end if;
  if p ? 'active' then d.active := coalesce((p->>'active')::boolean, true); end if;
  if p ? 'position' then d.position := coalesce(private.sales_num(p->>'position')::integer, 0); end if;
  d.label_fa := coalesce(nullif(d.label_fa, ''), nullif(d.label_en, ''));
  d.label_en := coalesce(nullif(d.label_en, ''), d.label_fa);
  if d.label_fa is null or d.type not in ('text', 'number', 'date', 'select', 'yes_no') then
    raise exception 'sales: invalid input' using errcode = '22023';
  end if;
  if p_id is null then
    select coalesce(max(position), 0) + 1 into d.position from public.sales_field_defs
     where company_id = v_company and entity = d.entity;
    -- The key is made here and never changes: x_ + the English label, made unique.
    v_key := left(btrim(regexp_replace(lower(d.label_en), '[^a-z0-9]+', '_', 'g'), '_'), 30);
    if v_key = '' then v_key := substr(md5(d.label_fa || clock_timestamp()::text), 1, 8); end if;
    d.key := 'x_' || v_key;
    while exists (select 1 from public.sales_field_defs
                   where company_id = v_company and entity = d.entity and key = d.key) loop
      v_try := v_try + 1;
      d.key := 'x_' || left(v_key, 26) || '_' || v_try;
    end loop;
    insert into public.sales_field_defs (company_id, entity, key, label_fa, label_en, type, options,
                                         position, show_in_list, active)
      values (v_company, d.entity, d.key, d.label_fa, d.label_en, d.type, d.options, d.position,
              d.show_in_list, d.active) returning id into v_id;
  else
    update public.sales_field_defs set label_fa = d.label_fa, label_en = d.label_en, type = d.type,
      options = d.options, position = d.position, show_in_list = d.show_in_list, active = d.active
     where id = p_id;
  end if;
  select to_jsonb(x) - array['company_id', 'id'] into v_after from public.sales_field_defs x where x.id = v_id;
  v_changes := private.sales_diff(v_before, v_after);
  if p_id is null or v_changes <> '[]'::jsonb then
    perform private.sales_log(v_company, 'settings', v_id, d.label_fa, 'field',
      jsonb_build_object('op', private.sales_list_op(p_id is null, v_before, v_after), 'name', d.label_fa,
                         'name_en', d.label_en, 'entity', d.entity, 'key', v_after->>'key', 'changes', v_changes)
      || case when p_via is not null then jsonb_build_object('via', p_via) else '{}'::jsonb end);
  end if;
  return v_id;
exception when check_violation or not_null_violation or invalid_text_representation
          or string_data_right_truncation then
  raise exception 'sales: invalid input' using errcode = '22023';
end $$;

-- ---------------------------------------------------------------- single save (record fields now need sales_fields)
create or replace function public.app_sales_save_field(p_id uuid, p jsonb) returns uuid
  language plpgsql security definer set search_path = '' as $$
declare v_company uuid := private.sales_company();
  v_entity text;
begin
  perform private.sales_field_lock(v_company);
  if p_id is null then
    v_entity := p->>'entity';
  else
    select entity into v_entity from public.sales_field_defs where id = p_id and company_id = v_company;
    if not found then raise exception 'sales: not found' using errcode = 'P0002'; end if;
  end if;
  if v_entity = 'rfp' then
    if not private.sales_can('sales_fields') then
      raise exception 'sales: not allowed' using errcode = '42501';
    end if;
  elsif v_entity = 'item' then
    if not (private.sales_can('sales_settings') or private.sales_can('project_items')) then
      raise exception 'sales: not allowed' using errcode = '42501';
    end if;
  end if;  -- a new row with a missing / unknown entity fails in the helper as invalid input
  return private.sales_field_apply(v_company, p_id, p);
end $$;

-- ---------------------------------------------------------------- batch save (all or nothing)
create or replace function public.app_sales_save_fields(p_rows jsonb, p_import boolean default false)
  returns jsonb
  language plpgsql security definer set search_path = '' as $$
declare v_company uuid := private.sales_company();
  v_n integer; v_i integer; v_el jsonb; v_row jsonb; v_id uuid; v_ids uuid[] := '{}';
  d public.sales_field_defs; v_found boolean;
  v_rows jsonb[] := '{}'; v_merged jsonb[] := '{}'; v_all jsonb := '[]'; v_errors jsonb := '[]';
  v_fa text; v_en text; v_type text; v_opts text[]; v_active boolean; v_need boolean; v_ref text; v_bad boolean;
  v_added integer := 0; v_updated integer := 0; v_unchanged integer := 0;
  v_before jsonb; v_after jsonb; v_via text := case when p_import then 'import' else 'table' end;
  v_keys text[] := array['label_fa', 'label_en', 'type', 'options', 'show_in_list', 'active'];
begin
  if not (private.sales_can('sales_fields') and (not p_import or private.sales_can('sales_fields_io'))) then
    raise exception 'sales: not allowed' using errcode = '42501';
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 500 then
    raise exception 'sales: invalid input' using errcode = '22023';
  end if;
  perform private.sales_field_lock(v_company);
  v_n := jsonb_array_length(p_rows);

  -- Shape: every element an object; an id appears once.
  for v_i in 0 .. v_n - 1 loop
    v_el := p_rows->v_i;
    if jsonb_typeof(v_el) <> 'object' then raise exception 'sales: invalid input' using errcode = '22023'; end if;
    v_id := nullif(v_el->>'id', '')::uuid;
    if v_id is not null then
      if v_id = any (v_ids) then raise exception 'sales: invalid input' using errcode = '22023'; end if;
      v_ids := v_ids || v_id;
    end if;
  end loop;

  -- Validate every row before writing anything. v_all = every record field with this batch applied.
  for v_i in 0 .. v_n - 1 loop
    v_el := p_rows->v_i;
    v_id := nullif(v_el->>'id', '')::uuid;
    -- Only these keys count (no entity, key or position from a caller); a JSON null means "not sent".
    v_row := coalesce((select jsonb_object_agg(k, v_el->k) from unnest(v_keys) k
                        where v_el ? k and jsonb_typeof(v_el->k) <> 'null'), '{}');
    v_rows := v_rows || v_row;
    d := null; v_found := false;
    if v_id is not null then
      select * into d from public.sales_field_defs where id = v_id and company_id = v_company and entity = 'rfp';
      v_found := found;
      if not v_found then
        v_errors := v_errors || jsonb_build_object('index', v_i, 'code', 'not_found');
        v_merged := v_merged || jsonb_build_object('skip', true);
        continue;
      end if;
    end if;
    v_ref := coalesce(v_id::text, 'new:' || v_i);
    v_fa := case when v_row ? 'label_fa' then left(btrim(v_row->>'label_fa'), 80) when v_found then d.label_fa end;
    v_en := case when v_row ? 'label_en' then left(btrim(v_row->>'label_en'), 80) when v_found then d.label_en end;
    v_fa := coalesce(nullif(v_fa, ''), nullif(v_en, ''));
    v_en := coalesce(nullif(v_en, ''), v_fa);
    v_type := case when v_row ? 'type' then v_row->>'type' when v_found then d.type else 'text' end;
    v_opts := case when v_row ? 'options' and jsonb_typeof(v_row->'options') = 'array'
                   then coalesce((select array_agg(left(btrim(o), 80)) from jsonb_array_elements_text(v_row->'options') o
                                   where btrim(o) <> ''), '{}')
                   when v_found then d.options else '{}' end;
    v_active := case when v_row ? 'active' then (v_row->>'active')::boolean when v_found then d.active else true end;
    v_bad := false;
    if v_fa is null then
      v_errors := v_errors || jsonb_build_object('index', v_i, 'code', 'name_required'); v_bad := true;
    end if;
    if v_type not in ('text', 'number', 'date', 'select', 'yes_no') then
      v_errors := v_errors || jsonb_build_object('index', v_i, 'code', 'type_invalid');
    else
      if v_type = 'select' and cardinality(v_opts) = 0 then
        v_errors := v_errors || jsonb_build_object('index', v_i, 'code', 'values_required');
      end if;
      if v_found and v_row ? 'type' and v_type is distinct from d.type
         and private.sales_field_used(v_company, d.key) then
        v_errors := v_errors || jsonb_build_object('index', v_i, 'code', 'type_in_use');
      end if;
    end if;
    -- The name check runs only when this row changes a name (or is new / switched on): existing
    -- duplicates never block a row that leaves its names alone.
    v_need := not v_bad and v_active and (not v_found or v_fa is distinct from d.label_fa
              or v_en is distinct from d.label_en or (v_row ? 'active' and v_active and not d.active));
    v_merged := v_merged || jsonb_build_object('skip', false, 'ref', v_ref, 'fa', v_fa, 'en', v_en,
                                               'active', v_active, 'need', v_need);
    v_all := v_all || jsonb_build_object('ref', v_ref, 'fa', v_fa, 'en', v_en, 'active', v_active);
  end loop;

  -- The stored fields this batch does not touch.
  v_all := v_all || coalesce((select jsonb_agg(jsonb_build_object('ref', f.id::text, 'fa', f.label_fa,
                                     'en', f.label_en, 'active', f.active))
                                from public.sales_field_defs f
                               where f.company_id = v_company and f.entity = 'rfp' and f.id <> all (v_ids)), '[]');

  for v_i in 0 .. v_n - 1 loop
    continue when (v_merged[v_i + 1]->>'skip')::boolean or not (v_merged[v_i + 1]->>'need')::boolean;
    if exists (select 1 from jsonb_array_elements(v_all) o
                where o->>'ref' <> v_merged[v_i + 1]->>'ref' and (o->>'active')::boolean
                  and (private.sales_name_key(v_merged[v_i + 1]->>'fa') in (private.sales_name_key(o->>'fa'), private.sales_name_key(o->>'en'))
                       or private.sales_name_key(v_merged[v_i + 1]->>'en') in (private.sales_name_key(o->>'fa'), private.sales_name_key(o->>'en')))) then
      v_errors := v_errors || jsonb_build_object('index', v_i, 'code', 'name_taken');
    end if;
  end loop;

  if jsonb_array_length(v_errors) > 0 then
    return jsonb_build_object('ok', false, 'errors',
      (select jsonb_agg(e order by (e->>'index')::integer, o) from jsonb_array_elements(v_errors) with ordinality t(e, o)));
  end if;

  for v_i in 0 .. v_n - 1 loop
    v_id := nullif((p_rows->v_i)->>'id', '')::uuid;
    if v_id is null then
      perform private.sales_field_apply(v_company, null, v_rows[v_i + 1] || '{"entity":"rfp"}', v_via);
      v_added := v_added + 1;
    else
      select to_jsonb(f) - 'company_id' into v_before from public.sales_field_defs f where f.id = v_id;
      perform private.sales_field_apply(v_company, v_id, v_rows[v_i + 1], v_via);
      select to_jsonb(f) - 'company_id' into v_after from public.sales_field_defs f where f.id = v_id;
      if v_before = v_after then v_unchanged := v_unchanged + 1; else v_updated := v_updated + 1; end if;
    end if;
  end loop;
  return jsonb_build_object('ok', true, 'added', v_added, 'updated', v_updated, 'unchanged', v_unchanged);
exception when check_violation or not_null_violation or invalid_text_representation
          or string_data_right_truncation then
  raise exception 'sales: invalid input' using errcode = '22023';
end $$;

revoke all on function private.sales_field_lock(uuid), private.sales_field_used(uuid, text),
  private.sales_field_apply(uuid, uuid, jsonb, text) from public, anon, authenticated;
revoke all on function public.app_sales_save_fields(jsonb, boolean) from public, anon;
grant execute on function public.app_sales_save_fields(jsonb, boolean) to authenticated;

-- ---------------------------------------------------------------- bootstrap (caps + used)
create or replace function public.app_sales_bootstrap() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_company uuid := private.sales_company();
  -- FR-100: keys some record holds a value for, deleted records included (same rule as sales_field_used);
  -- one scan here, not one per field.
  v_used text[];
begin
  select coalesce(array_agg(distinct e.key), '{}') into v_used
    from public.sales_rfps r, jsonb_each_text(r.custom) e
   where r.company_id = v_company and nullif(btrim(e.value), '') is not null;
  return jsonb_build_object(
    'caps', jsonb_build_object(
      'edit', private.sales_can('sales', 'edit'),
      'prices', private.sales_can('sales_prices', 'read'),
      'prices_edit', private.sales_can('sales_prices', 'edit'),
      'bonds', private.sales_can('sales_bonds', 'read'),
      'bonds_edit', private.sales_can('sales_bonds', 'edit'),
      'decide', private.sales_can('sales_decide', 'edit'),
      'reports', private.sales_can('sales_reports', 'read'),
      'settings', private.sales_can('sales_settings', 'edit'),
      'items', private.sales_can('project_items', 'read'),
      'items_edit', private.sales_can('project_items', 'edit'),
      'remove_records', private.sales_is_admin(),
      'customers', private.sales_can('sales_customers', 'edit'),
      'customers_import', private.sales_can('sales_customers_import', 'edit'),
      'activity', private.sales_can('sales_activity', 'read'),
      'fields', private.sales_can('sales_fields', 'edit'),
      'fields_io', private.sales_can('sales_fields_io', 'edit')),
    'me', auth.uid(),
    'flows', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind,
                'name_fa', f.name_fa, 'name_en', f.name_en) order by f.kind), '[]'::jsonb)
                from public.sales_flows f where f.company_id = v_company),
    'stages', (select coalesce(jsonb_agg((to_jsonb(s) - 'company_id') order by s.flow_id, s.position), '[]'::jsonb)
                 from public.sales_stages s where s.company_id = v_company),
    'fields', (select coalesce(jsonb_agg((to_jsonb(d) - 'company_id')
                    || case when d.entity = 'rfp' then jsonb_build_object('used', d.key = any (v_used)) else '{}'::jsonb end
                    order by d.entity, d.position, d.label_en), '[]'::jsonb)
                 from public.sales_field_defs d where d.company_id = v_company),
    'customers', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'name_en', c.name_en, 'kind', c.kind,
                    'incomplete', cardinality(c.missing) > 0)
                    order by c.name), '[]'::jsonb) from public.sales_customers c where c.company_id = v_company),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name,
                 'personnel_no', p.personnel_no,
                 'role_ids', (select coalesce(jsonb_agg(ur.role_id), '[]'::jsonb)
                                from public.user_roles ur where ur.user_id = p.id))
                 order by p.full_name), '[]'::jsonb)
                 from public.profiles p where p.company_id = v_company and p.active),
    'roles', (select coalesce(jsonb_agg(jsonb_build_object('id', ro.id, 'name', ro.name) order by ro.name), '[]'::jsonb)
                from public.roles ro where ro.company_id = v_company),
    'currencies', (select coalesce(jsonb_agg((to_jsonb(c) - 'company_id') order by c.position, c.code), '[]'::jsonb)
                     from public.sales_currencies c where c.company_id = v_company),
    'settings', (select to_jsonb(st) - 'company_id' from public.sales_settings st where st.company_id = v_company),
    'batches', case when private.sales_can('sales_settings') then
      (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'file_name', b.file_name,
                'created_at', b.created_at, 'created_count', b.created_count, 'updated_count', b.updated_count,
                'skipped_count', b.skipped_count, 'kind', b.kind, 'closed', b.closed,
                'records', (select count(*) from public.sales_rfps r where b.id = any (r.import_batches)),
                'untouched', (select count(*) from public.sales_rfps r
                               where b.id = any (r.import_batches) and not r.edited_after_import))
              order by b.created_at desc), '[]'::jsonb)
         from public.sales_import_batches b where b.company_id = v_company and b.kind <> 'customers')
      else '[]'::jsonb end);
end $$;

-- ---------------------------------------------------------------- ledger import: no field creation (D15)
create or replace function public.app_sales_import(p_file text, p_rows jsonb, p_fields jsonb DEFAULT '[]'::jsonb, p_people jsonb DEFAULT '{}'::jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_company uuid := private.sales_company('sales_settings', 'edit');
  v_flow uuid; v_batch uuid; v_row jsonb; v_num numeric; v_rec integer; v_created integer := 0;
  v_updated integer := 0; v_skipped integer := 0; v_deleted integer := 0; r public.sales_rfps; v_buyer uuid; v_client uuid;
  v_stage uuid; v_status text; v_owner uuid; v_name text; v_custom jsonb; v_map jsonb := '{}';
  v_header text; v_key text; v_try integer; v_b jsonb; v_id uuid; v_title text; v_form text;
  v_kind text; v_seq integer; v_bstatus text; v_reasons jsonb := '[]'; v_fid uuid;
  -- Values a caller may not edit by hand are not written by their import either.
  v_prices boolean := private.sales_can('sales_prices'); v_bonds boolean := private.sales_can('sales_bonds');
begin
  perform private.sales_customer_lock(v_company);  -- FR-98 lock order
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 5000
     or jsonb_typeof(coalesce(p_fields, '[]')) <> 'array' or jsonb_typeof(coalesce(p_people, '{}')) <> 'object' then
    raise exception 'sales: invalid input' using errcode = '22023';
  end if;
  select id into v_flow from public.sales_flows where company_id = v_company and kind = 'contract';
  insert into public.sales_import_batches (company_id, file_name, created_by)
    values (v_company, nullif(left(btrim(coalesce(p_file, '')), 200), ''), auth.uid()) returning id into v_batch;
  -- FR-99: customers this import creates log their source (private.sales_customer reads it).
  perform set_config('bj.sales_source', 'ledger_import:' || v_batch::text, true);

  -- Extra columns the importer asked to keep (FR-100 D15): each goes into an ACTIVE record field whose
  -- English or Farsi name matches the header; a column with no such field is dropped (fields are made in
  -- Settings › Fields, never by an import).
  for v_header in select btrim(h) from jsonb_array_elements_text(coalesce(p_fields, '[]')) h loop
    continue when v_header = '' or v_map ? v_header;
    v_key := null;
    select key into v_key from public.sales_field_defs
     where company_id = v_company and entity = 'rfp' and active
       and (private.sales_name_key(label_en) = private.sales_name_key(v_header)
            or private.sales_name_key(label_fa) = private.sales_name_key(v_header))
     order by position, key limit 1;
    continue when v_key is null;
    v_map := v_map || jsonb_build_object(v_header, v_key);
  end loop;

  for v_row in select * from jsonb_array_elements(p_rows) loop
    begin
      v_num := private.sales_num(v_row->>'rec');
      if jsonb_typeof(v_row) <> 'object' or v_num is null or v_num < 1 or v_num <> trunc(v_num)
         or v_num > 2147483647 then
        v_skipped := v_skipped + 1;
        v_reasons := v_reasons || jsonb_build_object('rec', v_row->>'rec', 'reason', 'bad_rec');
        continue;
      end if;
      v_rec := v_num::integer;
      -- A deleted record is never revived or duplicated by an import: the row is skipped.
      perform 1 from public.sales_rfps
        where company_id = v_company and record_no = v_rec and deleted_at is not null for update;
      if found then
        v_skipped := v_skipped + 1; v_deleted := v_deleted + 1;
        v_reasons := v_reasons || jsonb_build_object('rec', v_rec, 'reason', 'deleted');
        continue;
      end if;
      -- A record made in the app is never overwritten by a ledger row with its number.
      if exists (select 1 from public.sales_rfps
                  where company_id = v_company and record_no = v_rec and import_batch_id is null) then
        v_skipped := v_skipped + 1;
        v_reasons := v_reasons || jsonb_build_object('rec', v_rec, 'reason', 'exists_in_app');
        continue;
      end if;
      v_buyer := private.sales_customer(v_company, v_row->>'buyer', v_row->>'kind');
      v_client := private.sales_customer(v_company, v_row->>'client', null);

      -- Status → stage: by the stage's English name, else by what the word means.
      v_status := lower(btrim(coalesce(v_row->>'status', '')));
      select id into v_stage from public.sales_stages
       where flow_id = v_flow and active and (code = v_status or lower(name_en) = v_status)
       order by (code = v_status) desc nulls last, position limit 1;
      if v_stage is null then
        select id into v_stage from public.sales_stages
         where flow_id = v_flow and active
           and kind = case when v_status like 'finish%' then 'done'
                           when v_status like 'cancel%' then 'cancelled' else 'open' end
         order by position limit 1;
      end if;
      if v_stage is null then
        select id into v_stage from public.sales_stages where flow_id = v_flow and active order by position limit 1;
      end if;

      -- In-charge person: the preview's choice, else an exact name match, else kept as text.
      v_name := nullif(regexp_replace(btrim(coalesce(v_row->>'in_charge', '')), '\s+', ' ', 'g'), '');
      v_owner := private.sales_uuid(p_people->>coalesce(v_row->>'in_charge', ''));
      if v_owner is not null and not exists (
           select 1 from public.profiles where id = v_owner and company_id = v_company) then
        v_owner := null;
      end if;
      if v_owner is null and v_name is not null then
        select p.id into v_owner from public.sales_name_aliases a
          join public.profiles p on p.id = a.target_id and p.company_id = v_company
         where a.company_id = v_company and a.kind = 'person' and a.alias_key = private.sales_name_key(v_name);
      end if;
      if v_owner is null and v_name is not null then
        select id into v_owner from public.profiles
         where company_id = v_company and private.sales_name_key(full_name) = private.sales_name_key(v_name)
         order by active desc limit 1;
      end if;

      select coalesce(jsonb_object_agg(v_map->>e.key, e.value), '{}'::jsonb) into v_custom
        from jsonb_each(case when jsonb_typeof(v_row->'custom') = 'object' then v_row->'custom' else '{}'::jsonb end) e
       where v_map ? e.key and jsonb_typeof(e.value) = 'string' and btrim(e.value #>> '{}') <> '';
      v_title := nullif(left(btrim(coalesce(v_row->>'description', '')), 300), '');

      select * into r from public.sales_rfps where company_id = v_company and record_no = v_rec for update;
      if not found then
        insert into public.sales_rfps (company_id, record_no, title, flow_id, stage_id, bid_result,
                                       import_batch_id, import_batches, created_by, updated_by)
          values (v_company, v_rec, coalesce(v_title, 'Record ' || v_rec), v_flow, v_stage, 'won',
                  v_batch, array[v_batch], auth.uid(), auth.uid())
          returning * into r;
        v_created := v_created + 1;
      else
        v_updated := v_updated + 1;
      end if;

      update public.sales_rfps set
        buyer_id = coalesce(v_buyer, buyer_id), client_id = coalesce(v_client, client_id),
        customer_ref = coalesce(nullif(left(btrim(coalesce(v_row->>'customer_ref', '')), 200), ''), customer_ref),
        project_site = coalesce(nullif(left(btrim(coalesce(v_row->>'project_site', '')), 200), ''), project_site),
        title = coalesce(v_title, title),
        description = coalesce(v_title, description),
        owner_id = coalesce(v_owner, owner_id),
        in_charge_text = coalesce(left(v_name, 200), in_charge_text),
        currency = coalesce(case when private.sales_currency_ok(v_company, nullif(v_row->>'currency', ''), currency)
                                 then nullif(v_row->>'currency', '') end, currency),
        total_value = coalesce(case when v_prices and private.sales_num(v_row->>'total_value') >= 0
                                    then round(private.sales_num(v_row->>'total_value'), 2) end, total_value),
        order_date = coalesce(private.sales_date(v_row->>'order_date'), order_date),
        contract_start = coalesce(private.sales_date(v_row->>'contract_start'), contract_start),
        delivery_amount = coalesce(case when private.sales_num(v_row->>'delivery_amount') >= 0
                                        then private.sales_num(v_row->>'delivery_amount') end, delivery_amount),
        delivery_unit = coalesce(case when v_row->>'delivery_unit' in ('day','week','month')
                                      then v_row->>'delivery_unit' end, delivery_unit),
        delivery_text = coalesce(nullif(left(btrim(coalesce(v_row->>'delivery_text', '')), 100), ''), delivery_text),
        delivery_date = coalesce(private.sales_date(v_row->>'delivery_date'), delivery_date),
        prepayment = coalesce(case v_row->>'prepayment' when 'true' then true when 'false' then false end, prepayment),
        prepayment_date = coalesce(private.sales_date(v_row->>'prepayment_date'), prepayment_date),
        addendum = coalesce(case v_row->>'addendum' when 'true' then true when 'false' then false end, addendum),
        custom = custom || v_custom,
        -- A ledger row is a contract. The stage follows the ledger until someone works on
        -- the record here.
        flow_id = v_flow,
        stage_id = case when flow_id <> v_flow or not edited_after_import then v_stage else stage_id end,
        bid_result = coalesce(bid_result, 'won'),
        import_batches = case when v_batch = any(import_batches) then import_batches
                              else array_append(import_batches, v_batch) end,
        updated_by = auth.uid(), updated_at = now()
      where id = r.id;

      -- Guarantees and payments this import wrote before are updated in place (by kind and
      -- position); what finance typed here (status, expiry, bank) is kept.
      for v_b in select * from jsonb_array_elements(
          case when v_bonds and jsonb_typeof(v_row->'bonds') = 'array' then v_row->'bonds' else '[]'::jsonb end) loop
        v_kind := v_b->>'kind'; v_seq := private.sales_num(v_b->>'seq')::integer;
        continue when v_kind is null or v_kind not in ('performance', 'advance_payment')
                   or v_seq is null or v_seq not between 1 and 20;
        v_form := case when v_b->>'form' in ('bank', 'safteh', 'cheque') then v_b->>'form' end;
        v_bstatus := case when v_b->>'status' = 'void' then 'void' when v_form is not null then 'issued' else 'needed' end;
        update public.sales_bonds set
          percent = coalesce(case when private.sales_num(v_b->>'percent') between 0 and 1
                                  then private.sales_num(v_b->>'percent') end, percent),
          form = coalesce(v_form, form),
          amount = coalesce(case when private.sales_num(v_b->>'amount') >= 0
                                 then round(private.sales_num(v_b->>'amount'), 2) end, amount),
          issued_on = coalesce(private.sales_date(v_b->>'issued_on'), issued_on),
          status = case when status = 'needed' or v_bstatus = 'void' then v_bstatus else status end,
          note = coalesce(nullif(left(btrim(coalesce(v_b->>'note', '')), 2000), ''), note)
        where rfp_id = r.id and kind = v_kind and seq = v_seq and imported;
        if not found then
          insert into public.sales_bonds (company_id, rfp_id, kind, seq, percent, form, amount, currency,
                                          issued_on, status, note, imported)
          values (v_company, r.id, v_kind, v_seq,
                  case when private.sales_num(v_b->>'percent') between 0 and 1 then private.sales_num(v_b->>'percent') end,
                  v_form,
                  case when private.sales_num(v_b->>'amount') >= 0 then round(private.sales_num(v_b->>'amount'), 2) end,
                  case when private.sales_currency_ok(v_company, nullif(v_row->>'currency', ''),
                         (select x.currency from public.sales_rfps x where x.id = r.id))
                       then nullif(v_row->>'currency', '') end,
                  private.sales_date(v_b->>'issued_on'), v_bstatus,
                  nullif(left(btrim(coalesce(v_b->>'note', '')), 2000), ''), true);
        end if;
      end loop;
      for v_b in select * from jsonb_array_elements(
          case when v_bonds and jsonb_typeof(v_row->'payments') = 'array' then v_row->'payments' else '[]'::jsonb end) loop
        v_seq := private.sales_num(v_b->>'seq')::integer;
        continue when v_seq is null or v_seq not between 1 and 50;
        update public.sales_payments set
          amount = coalesce(case when private.sales_num(v_b->>'amount') >= 0
                                 then round(private.sales_num(v_b->>'amount'), 2) end, amount),
          paid_on = coalesce(private.sales_date(v_b->>'paid_on'), paid_on)
        where rfp_id = r.id and seq = v_seq and imported;
        if not found then
          insert into public.sales_payments (company_id, rfp_id, seq, amount, paid_on, imported)
          values (v_company, r.id, v_seq,
                  case when private.sales_num(v_b->>'amount') >= 0 then round(private.sales_num(v_b->>'amount'), 2) end,
                  private.sales_date(v_b->>'paid_on'), true);
        end if;
      end loop;

      insert into public.sales_events (company_id, rfp_id, actor_id, kind, body)
        values (v_company, r.id, auth.uid(), 'import', jsonb_build_object('batch', v_batch));
      perform private.sales_sync_deadlines(r.id, true);
    exception when others then
      -- One unreadable row must not lose the rest of the file.
      v_skipped := v_skipped + 1;
      v_reasons := v_reasons || jsonb_build_object('rec', v_row->>'rec', 'reason', 'unreadable');
    end;
  end loop;

  update public.sales_import_batches
     set created_count = v_created, updated_count = v_updated, skipped_count = v_skipped where id = v_batch;
  update public.sales_settings set next_record_no = greatest(next_record_no,
      (select coalesce(max(record_no), 0) + 1 from public.sales_rfps where company_id = v_company))
   where company_id = v_company;
  perform set_config('bj.sales_source', '', true);
  perform private.sales_log(v_company, 'import', v_batch, nullif(left(btrim(coalesce(p_file, '')), 200), ''),
    'ledger_import', jsonb_build_object('file', nullif(left(btrim(coalesce(p_file, '')), 200), ''),
      'created', v_created, 'updated', v_updated, 'skipped', v_skipped, 'deleted', v_deleted));
  return jsonb_build_object('batch_id', v_batch, 'created', v_created, 'updated', v_updated,
    'skipped', v_skipped, 'skipped_rows', v_reasons, 'deleted', v_deleted);
end $$;
