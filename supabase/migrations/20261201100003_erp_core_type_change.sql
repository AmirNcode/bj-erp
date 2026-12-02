-- ERP tables engine (FR-102) Task 4: field type change with dry run (spec §7.4, A2).
-- Adds private.erp_convert_cell + public.app_erp_change_type. Touches no existing function or table.

-- Converts one non-empty cell. Returns the new value; SQL NULL = empty (key stays absent);
-- JSON 'null' = this value does not convert (the caller counts it as failing).
create function private.erp_convert_cell(p_from text, p_to text, p_cell jsonb, p_from_cfg jsonb, p_dec int,
    p_optmap jsonb) returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare
  v_s text; v_n numeric; v_d date; v_y int; v_m int; v_dd int; v_len int; v_names text[] := '{}'; v_name text;
  e jsonb; v_out text; v_id text; v_start date; v_end date;
begin
  if p_cell is null or jsonb_typeof(p_cell) = 'null' then return null; end if;

  if p_to = 'text' then
    if p_from = 'long_text' then
      v_s := p_cell #>> '{}';
      if char_length(v_s) > 10000 or v_s ~ '[\r\n]' then return 'null'::jsonb; end if;
      return p_cell;
    elsif p_from in ('number', 'money', 'date') then
      v_out := p_cell #>> '{}';
    elsif p_from = 'checkbox' then
      v_out := '✓';
    elsif p_from = 'person' then
      select pr.full_name into v_out from public.profiles pr where pr.id = (p_cell #>> '{}')::uuid;
      if v_out is null then return 'null'::jsonb; end if;
    elsif p_from = 'single_select' then
      select o->>'name_fa' into v_out from jsonb_array_elements(coalesce(p_from_cfg->'options', '[]'::jsonb)) o
       where o->>'id' = p_cell #>> '{}';
      if v_out is null then return 'null'::jsonb; end if;
    elsif p_from = 'multi_select' then
      for e in select x from jsonb_array_elements(p_cell) x loop
        select o->>'name_fa' into v_name from jsonb_array_elements(coalesce(p_from_cfg->'options', '[]'::jsonb)) o
         where o->>'id' = e #>> '{}';
        if v_name is null then return 'null'::jsonb; end if;
        v_names := v_names || v_name;
      end loop;
      v_out := array_to_string(v_names, '، ');
    else
      return 'null'::jsonb;
    end if;
    if v_out is null or char_length(v_out) > 10000 then return 'null'::jsonb; end if;
    if v_out = '' then return null; end if;
    return to_jsonb(v_out);

  elsif p_to = 'long_text' then
    return p_cell;

  elsif p_to = 'number' and p_from = 'text' then
    v_s := translate(btrim(p_cell #>> '{}'), '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789');
    v_s := replace(replace(replace(v_s, ',', ''), '٬', ''), '٫', '.');
    if char_length(v_s) > 40 or v_s !~ '^[+-]?[0-9]+(\.[0-9]+)?$' then return 'null'::jsonb; end if;
    v_n := v_s::numeric;
    if abs(v_n) >= 1e15 then return 'null'::jsonb; end if;
    return to_jsonb(trim_scale(round(v_n, p_dec)));

  elsif p_to = 'date' then
    v_s := translate(btrim(p_cell #>> '{}'), '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789');
    if v_s ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
      begin
        v_d := v_s::date;
      exception when others then return 'null'::jsonb; end;
      if to_char(v_d, 'YYYY-MM-DD') <> v_s then return 'null'::jsonb; end if;
      return to_jsonb(v_s);
    elsif v_s ~ '^[0-9]{4}/[0-9]{1,2}/[0-9]{1,2}$' then
      v_y := split_part(v_s, '/', 1)::int; v_m := split_part(v_s, '/', 2)::int; v_dd := split_part(v_s, '/', 3)::int;
      select jm.gregorian_start, jm.gregorian_end into v_start, v_end from public.jalali_months jm
       where jm.jalali_year = v_y and jm.jalali_month = v_m;
      if not found or v_dd < 1 or v_dd > (v_end - v_start + 1) then return 'null'::jsonb; end if;
      return to_jsonb(to_char(v_start + (v_dd - 1), 'YYYY-MM-DD'));
    end if;
    return 'null'::jsonb;

  elsif p_to = 'single_select' and p_from = 'text' then
    v_id := p_optmap ->> private.erp_name_key(p_cell #>> '{}');
    if v_id is null then return 'null'::jsonb; end if;
    return to_jsonb(v_id);

  elsif p_to = 'multi_select' and p_from = 'single_select' then
    return jsonb_build_array(p_cell);

  elsif p_to = 'single_select' and p_from = 'multi_select' then
    if jsonb_array_length(p_cell) > 1 then return 'null'::jsonb; end if;
    return p_cell -> 0;

  elsif p_to in ('money', 'number') and p_from in ('number', 'money') then
    return p_cell;
  end if;
  return 'null'::jsonb;
end; $$;

create function public.app_erp_change_type(p_field uuid, p_type text, p_config jsonb, p_dry_run boolean)
    returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_fields; v_tbl public.erp_tables; v_ok boolean; v_cfg jsonb;
  v_in jsonb; v_dec int := 0; v_map jsonb := '{}'; v_opts jsonb := '[]'; v_n int := 0; v_s text; v_k text;
  r record; v_new jsonb; v_good int := 0; v_bad int := 0; v_fail jsonb := '[]'; v_changes jsonb := '[]'; e jsonb;
  v_ver int; v_rv int; v_fid text;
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
    if p_type is null or p_type not in ('text','long_text','number','money','currency','date','single_select',
        'multi_select','checkbox','person','auto_number') then perform private.erp_invalid('bad_value', p_field); end if;
    if p_config is not null and jsonb_typeof(p_config) not in ('object', 'null') then
      perform private.erp_invalid('bad_value', p_field); end if;
    v_in := case when jsonb_typeof(p_config) = 'object' then p_config end;
    v_fid := p_field::text;

    v_ok := case
      when v_f.type in ('currency', 'auto_number') or p_type in ('currency', 'auto_number') then false
      when p_type = v_f.type then false
      when p_type = 'text' then true
      when p_type in ('long_text', 'date') then v_f.type = 'text'
      when p_type = 'number' then v_f.type in ('text', 'money')
      when p_type = 'money' then v_f.type = 'number'
      when p_type = 'single_select' then v_f.type in ('text', 'multi_select')
      when p_type = 'multi_select' then v_f.type = 'single_select'
      else false end;
    if not v_ok then perform private.erp_invalid('type_unsupported', p_field); end if;
    if v_tbl.primary_field_id = p_field and p_type not in ('text', 'number', 'date') then
      perform private.erp_invalid('primary_type', p_field); end if;

    -- the new config
    if p_type in ('single_select', 'multi_select') and v_f.type in ('single_select', 'multi_select') then
      v_cfg := v_f.config;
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
    else
      v_cfg := private.erp_field_config(p_type, null, null, v_tbl.id, p_field);
    end if;
    if p_type = 'number' then v_dec := coalesce((v_cfg ->> 'decimals')::int, 0); end if;

    -- convert (rows locked in id order, after the table row)
    perform 1 from (select x.id from public.erp_rows x where x.table_id = v_tbl.id and x.deleted_at is null
                     order by x.id for update) l;
    for r in select x.id, x.cells -> v_fid as cell from public.erp_rows x
              where x.table_id = v_tbl.id and x.deleted_at is null and x.cells ? v_fid
              order by x.created_at, x.id loop
      v_new := private.erp_convert_cell(v_f.type, p_type, r.cell, v_f.config, v_dec, v_map);
      if v_new = 'null'::jsonb then
        v_bad := v_bad + 1;
        if v_bad <= 50 then v_fail := v_fail || jsonb_build_array(jsonb_build_object('row_id', r.id, 'value', r.cell)); end if;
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
      update public.erp_rows set cells = cells || jsonb_build_object(v_fid, e -> 'n'), version = version + 1,
        updated_at = now(), updated_by = auth.uid() where id = (e ->> 'id')::uuid returning version into v_rv;
      perform private.erp_log('row', (e ->> 'id')::uuid, v_tbl.id, (e ->> 'id')::uuid, p_field, 'update', v_rv,
        e -> 'o', e -> 'n', null);
    end loop;
    return private.erp_field_json(p_field);
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

revoke all on function private.erp_convert_cell(text, text, jsonb, jsonb, int, jsonb) from public, anon, authenticated;
revoke all on function public.app_erp_change_type(uuid, text, jsonb, boolean) from public, anon;
grant execute on function public.app_erp_change_type(uuid, text, jsonb, boolean) to authenticated;
