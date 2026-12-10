-- ERP tables engine (FR-102), plan Task 2: rows - cell validation, create, save with per-cell merge /
-- conflict, soft delete, "use today's rate". Spec: docs/specs/2026-12-01-erp-tables-core-design.md §5.1,
-- §7.2, §7.5, D10, A1, A2, A4. Plan: docs/plans/2026-12-01-erp-tables-core.md, Task 2.
-- Also: private.erp_can now treats a retired module as closed for non-builders (Task 1 review finding).

-- ================================================================ access: retired module closes its tables
create or replace function private.erp_can(p_table uuid, p_level text) returns boolean
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_uid uuid := auth.uid(); v_co uuid; v_retired timestamptz; v_mretired timestamptz;
begin
  if v_uid is null or p_level not in ('view','edit') then return false; end if;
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
                   and (a.level = 'edit' or p_level = 'view'));
end; $$;

-- ================================================================ cell normalisation
-- Returns the normalised value, or SQL NULL (= remove the key). Raises erp: invalid input.
create function private.erp_cell(p_field public.erp_fields, p_value jsonb) returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_t text := jsonb_typeof(p_value); v_s text; v_n numeric; v_dec int;
  v_d date; v_c uuid; v_r jsonb; v_out jsonb; e jsonb; v_id text; v_ids text[] := '{}'; v_p uuid;
begin
  if not p_field.active then perform private.erp_invalid('retired', p_field.id); end if;
  if p_field.type = 'auto_number' then perform private.erp_invalid('bad_value', p_field.id); end if;
  if p_value is null or v_t = 'null' then return null; end if;

  if p_field.type in ('text', 'long_text') then
    if v_t <> 'string' then perform private.erp_invalid('bad_value', p_field.id); end if;
    v_s := regexp_replace(p_value #>> '{}', '^\s+|\s+$', '', 'g');
    if v_s = '' then return null; end if;
    if char_length(v_s) > (case when p_field.type = 'text' then 10000 else 100000 end) then
      perform private.erp_invalid('too_long', p_field.id); end if;
    return to_jsonb(v_s);

  elsif p_field.type in ('number', 'money') then
    if v_t <> 'number' then perform private.erp_invalid('bad_value', p_field.id); end if;
    v_n := (p_value #>> '{}')::numeric;
    if abs(v_n) >= 1e15 then perform private.erp_invalid('bad_value', p_field.id); end if;
    v_dec := case when p_field.type = 'money' then 4 else coalesce((p_field.config->>'decimals')::int, 0) end;
    return to_jsonb(trim_scale(round(v_n, v_dec)));

  elsif p_field.type = 'currency' then
    if v_t <> 'object' or jsonb_typeof(p_value->'c') is distinct from 'string' then
      perform private.erp_invalid('bad_currency', p_field.id); end if;
    begin v_c := (p_value->>'c')::uuid;
    exception when invalid_text_representation then perform private.erp_invalid('bad_currency', p_field.id); end;
    if not exists (select 1 from public.erp_currencies c where c.id = v_c and c.company_id = v_co and c.active) then
      perform private.erp_invalid('bad_currency', p_field.id); end if;
    v_r := p_value->'r';
    if v_r is not null and jsonb_typeof(v_r) <> 'null' then
      if jsonb_typeof(v_r) <> 'number' then perform private.erp_invalid('bad_value', p_field.id); end if;
      v_n := (v_r #>> '{}')::numeric;
      if v_n <= 0 or v_n >= 1e15 then perform private.erp_invalid('bad_value', p_field.id); end if;
      v_r := to_jsonb(trim_scale(v_n));
    else
      v_r := 'null'::jsonb;
    end if;
    return jsonb_build_object('c', v_c, 'r', v_r);

  elsif p_field.type = 'date' then
    if v_t <> 'string' or (p_value #>> '{}') !~ '^\d{4}-\d{2}-\d{2}$' then
      perform private.erp_invalid('bad_value', p_field.id); end if;
    begin v_d := (p_value #>> '{}')::date;
    exception when invalid_datetime_format or datetime_field_overflow then
      perform private.erp_invalid('bad_value', p_field.id); end;
    if to_char(v_d, 'YYYY-MM-DD') <> (p_value #>> '{}') then perform private.erp_invalid('bad_value', p_field.id); end if;
    return to_jsonb(to_char(v_d, 'YYYY-MM-DD'));

  elsif p_field.type = 'single_select' then
    if v_t <> 'string' then perform private.erp_invalid('bad_value', p_field.id); end if;
    if not exists (select 1 from jsonb_array_elements(coalesce(p_field.config->'options', '[]'::jsonb)) o
                    where o->>'id' = p_value #>> '{}' and (o->>'active')::boolean) then
      perform private.erp_invalid('bad_option', p_field.id); end if;
    return p_value;

  elsif p_field.type = 'multi_select' then
    if v_t <> 'array' then perform private.erp_invalid('bad_value', p_field.id); end if;
    for e in select x from jsonb_array_elements(p_value) x loop
      if jsonb_typeof(e) <> 'string' then perform private.erp_invalid('bad_value', p_field.id); end if;
      v_id := e #>> '{}';
      if not exists (select 1 from jsonb_array_elements(coalesce(p_field.config->'options', '[]'::jsonb)) o
                      where o->>'id' = v_id and (o->>'active')::boolean) then
        perform private.erp_invalid('bad_option', p_field.id); end if;
      if not (v_id = any(v_ids)) then v_ids := v_ids || v_id; end if;
    end loop;
    if coalesce(array_length(v_ids, 1), 0) = 0 then return null; end if;
    return to_jsonb(v_ids);

  elsif p_field.type = 'checkbox' then
    if v_t <> 'boolean' then perform private.erp_invalid('bad_value', p_field.id); end if;
    return case when (p_value #>> '{}')::boolean then 'true'::jsonb end;

  elsif p_field.type = 'person' then
    if v_t <> 'string' then perform private.erp_invalid('bad_value', p_field.id); end if;
    begin v_p := (p_value #>> '{}')::uuid;
    exception when invalid_text_representation then perform private.erp_invalid('bad_person', p_field.id); end;
    if not exists (select 1 from public.profiles pr where pr.id = v_p and pr.company_id = v_co and pr.active)
       or private.is_test_account(v_p) then
      perform private.erp_invalid('bad_person', p_field.id); end if;
    return to_jsonb(v_p);
  end if;
  perform private.erp_invalid('bad_value', p_field.id);
  return null;
end; $$;

create function private.erp_row_json(r public.erp_rows) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select jsonb_build_object('id', r.id, 'version', r.version, 'auto_no', r.auto_no, 'cells', r.cells,
    'created_at', r.created_at, 'created_by', r.created_by, 'updated_at', r.updated_at, 'updated_by', r.updated_by);
$$;

-- ================================================================ create
create function public.app_erp_create_row(p_table uuid, p_id uuid default null, p_cells jsonb default '{}',
    p_client_op uuid default null) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_res jsonb; v_tbl public.erp_tables; v_id uuid; v_f public.erp_fields;
  v_key text; v_val jsonb; v_new jsonb; v_cells jsonb := '{}'; v_no bigint; v_row public.erp_rows; v_out jsonb;
begin
  if v_co is null or not private.erp_can(p_table, 'edit') then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  p_cells := coalesce(p_cells, '{}'::jsonb);
  if jsonb_typeof(p_cells) <> 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    select * into v_tbl from public.erp_tables where id = p_table and company_id = v_co for no key update;
    if not found then raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_res := private.erp_op_get(p_client_op);
    if v_res is not null then return v_res; end if;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    v_id := coalesce(p_id, gen_random_uuid());
    if exists (select 1 from public.erp_rows r where r.id = v_id) then perform private.erp_invalid('bad_value'); end if;
    for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
      begin
        select * into v_f from public.erp_fields f where f.id = v_key::uuid and f.table_id = p_table;
      exception when invalid_text_representation then
        perform private.erp_invalid('bad_value');
      end;
      if not found then perform private.erp_invalid('bad_value'); end if;
      v_new := private.erp_cell(v_f, v_val);
      if v_new is not null then v_cells := v_cells || jsonb_build_object(v_key, v_new); end if;
    end loop;
    if exists (select 1 from public.erp_fields f where f.table_id = p_table and f.type = 'auto_number') then
      update public.erp_tables set auto_seq = auto_seq + 1 where id = p_table returning auto_seq into v_no;
    end if;
    insert into public.erp_rows(id, company_id, table_id, cells, version, auto_no, created_by, updated_by)
      values (v_id, v_co, p_table, v_cells, 1, v_no, auth.uid(), auth.uid()) returning * into v_row;
    perform private.erp_log('row', v_id, p_table, v_id, null, 'create', 1, null, v_cells, p_client_op);
    v_out := private.erp_row_json(v_row);
    perform private.erp_op_put(p_client_op, 'create_row', v_out);
    return v_out;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

-- ================================================================ save (per-cell merge)
create function public.app_erp_save_row(p_row uuid, p_base_version int, p_schema_version int, p_cells jsonb,
    p_client_op uuid default null) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_res jsonb; v_table uuid; v_tbl public.erp_tables; v_row public.erp_rows;
  v_key text; v_val jsonb; v_f public.erp_fields; v_fid uuid; v_keys uuid[] := '{}'; v_new jsonb; v_old jsonb;
  v_cells jsonb; v_changed jsonb := '[]'; v_conf jsonb; v_ver int; v_out jsonb; e jsonb;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select r.table_id into v_table from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can(v_table, 'edit') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p_base_version is null or p_schema_version is null or jsonb_typeof(p_cells) is distinct from 'object' then
    perform private.erp_invalid('bad_value'); end if;
  begin
    select * into v_tbl from public.erp_tables where id = v_table for share;
    select * into v_row from public.erp_rows where id = p_row for update;
    v_res := private.erp_op_get(p_client_op);
    if v_res is not null then return v_res; end if;
    if v_row.deleted_at is not null then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    -- keys must be fields of this table
    for v_key in select k.key from jsonb_each(p_cells) k loop
      begin v_fid := v_key::uuid;
      exception when invalid_text_representation then perform private.erp_invalid('bad_value'); end;
      if not exists (select 1 from public.erp_fields f where f.id = v_fid and f.table_id = v_table) then
        perform private.erp_invalid('bad_value', v_fid); end if;
      v_keys := v_keys || v_fid;
    end loop;
    -- 3. schema changed after the client's schema version
    if exists (select 1 from public.erp_changes c
                where c.entity = 'field' and c.table_id = v_table and c.field_id = any(v_keys)
                  and c.op in ('retire', 'type') and c.row_version > p_schema_version) then
      raise exception 'erp: conflict' using errcode = '40001',
        detail = jsonb_build_object('reason', 'schema', 'conflicts', '[]'::jsonb)::text;
    end if;
    -- 4. cells changed after the client's row version
    select coalesce(jsonb_agg(jsonb_build_object('field_id', c.field_id, 'value', v_row.cells -> c.field_id::text,
             'actor_name', pr.full_name, 'at', c.at) order by c.seq), '[]'::jsonb) into v_conf
      from (select distinct on (x.field_id) x.* from public.erp_changes x
             where x.entity = 'row' and x.row_id = p_row and x.field_id = any(v_keys) and x.row_version > p_base_version
             order by x.field_id, x.seq desc) c
      left join public.profiles pr on pr.id = c.actor;
    if jsonb_array_length(v_conf) > 0 then
      raise exception 'erp: conflict' using errcode = '40001',
        detail = jsonb_build_object('reason', 'cell', 'conflicts', v_conf)::text;
    end if;
    -- 5. normalise; keep only real changes
    v_cells := v_row.cells;
    for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
      select * into v_f from public.erp_fields f where f.id = v_key::uuid;
      v_new := private.erp_cell(v_f, v_val);
      v_old := v_row.cells -> v_key;
      if v_new is not distinct from v_old then continue; end if;
      v_cells := case when v_new is null then v_cells - v_key else v_cells || jsonb_build_object(v_key, v_new) end;
      v_changed := v_changed || jsonb_build_array(jsonb_build_object('f', v_key, 'o', v_old, 'n', v_new));
    end loop;
    if jsonb_array_length(v_changed) = 0 then
      v_out := private.erp_row_json(v_row);
      perform private.erp_op_put(p_client_op, 'save_row', v_out);
      return v_out;
    end if;
    -- 6. apply and log
    update public.erp_rows set cells = v_cells, version = version + 1, updated_at = now(), updated_by = auth.uid()
      where id = p_row returning * into v_row;
    for e in select x from jsonb_array_elements(v_changed) x loop
      perform private.erp_log('row', p_row, v_table, p_row, (e->>'f')::uuid, 'update', v_row.version,
        nullif(e->'o', 'null'::jsonb), nullif(e->'n', 'null'::jsonb), p_client_op);
    end loop;
    v_out := private.erp_row_json(v_row);
    perform private.erp_op_put(p_client_op, 'save_row', v_out);
    return v_out;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

-- ================================================================ delete (soft)
create function public.app_erp_delete_rows(p_ids uuid[], p_client_op uuid default null) returns int
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_ids uuid[]; v_found int; v_tables int; v_table uuid; v_tbl public.erp_tables;
  v_res jsonb; v_live int; v_id uuid; v_ver int;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select coalesce(array_agg(distinct x), '{}') into v_ids from unnest(p_ids) as u(x) where x is not null;
  if coalesce(array_length(v_ids, 1), 0) = 0 then return 0; end if;
  select count(*), count(distinct r.table_id), min(r.table_id::text)::uuid into v_found, v_tables, v_table
    from public.erp_rows r where r.id = any(v_ids) and r.company_id = v_co;
  if v_found < array_length(v_ids, 1) then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_tables <> 1 or not private.erp_can(v_table, 'edit') then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_tbl from public.erp_tables where id = v_table for share;
  v_res := private.erp_op_get(p_client_op);
  if v_res is not null then return (v_res #>> '{}')::int; end if;
  if v_tbl.retired_at is not null
     or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
    perform private.erp_invalid('retired'); end if;
  perform 1 from (select r.id from public.erp_rows r where r.id = any(v_ids) order by r.id for update) l;
  select count(*) into v_live from public.erp_rows r where r.id = any(v_ids) and r.deleted_at is null;
  if v_live < array_length(v_ids, 1) then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  for v_id in select x from unnest(v_ids) as u(x) order by x loop
    update public.erp_rows set deleted_at = now(), deleted_by = auth.uid(), version = version + 1,
      updated_at = now(), updated_by = auth.uid() where id = v_id returning version into v_ver;
    perform private.erp_log('row', v_id, v_table, v_id, null, 'delete', v_ver, null, null, p_client_op);
  end loop;
  perform private.erp_op_put(p_client_op, 'delete_rows', to_jsonb(array_length(v_ids, 1)));
  return array_length(v_ids, 1);
end; $$;

-- ================================================================ use today's rate
create function public.app_erp_use_today_rate(p_row uuid, p_field uuid, p_base_version int) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_table uuid; v_f public.erp_fields; v_cell jsonb; v_rate numeric; v_ver int;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select r.table_id, r.cells -> p_field::text into v_table, v_cell
    from public.erp_rows r where r.id = p_row and r.company_id = v_co and r.deleted_at is null;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can(v_table, 'edit') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_fields f where f.id = p_field and f.table_id = v_table;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_f.type <> 'currency' then perform private.erp_invalid('bad_currency', p_field); end if;
  select c.general_rate into v_rate from public.erp_currencies c
   where c.company_id = v_co and c.id::text = v_cell ->> 'c';
  if v_rate is null then perform private.erp_invalid('bad_currency', p_field); end if;
  select t.schema_version into v_ver from public.erp_tables t where t.id = v_table;
  return public.app_erp_save_row(p_row, p_base_version, v_ver,
    jsonb_build_object(p_field::text, jsonb_build_object('c', v_cell ->> 'c', 'r', trim_scale(v_rate))));
end; $$;

-- ================================================================ grants
revoke all on function private.erp_cell(public.erp_fields, jsonb), private.erp_row_json(public.erp_rows)
  from public, anon, authenticated;
revoke all on function public.app_erp_create_row(uuid, uuid, jsonb, uuid),
  public.app_erp_save_row(uuid, int, int, jsonb, uuid), public.app_erp_delete_rows(uuid[], uuid),
  public.app_erp_use_today_rate(uuid, uuid, int) from public, anon;
grant execute on function public.app_erp_create_row(uuid, uuid, jsonb, uuid),
  public.app_erp_save_row(uuid, int, int, jsonb, uuid), public.app_erp_delete_rows(uuid[], uuid),
  public.app_erp_use_today_rate(uuid, uuid, int) to authenticated;
