-- FR-104: Province / City cells and rows (clear a city when its province changes), filters / sort / search,
-- phone key search, default values on row creation, form checks.

-- Every listed City cell of the merged cells needs its Province cell, and must belong to it.
-- p_only = the City fields to check (null = all of the table).
create or replace function private.erp_city_check(p_table uuid, p_cells jsonb, p_only uuid[]) returns void
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare f record; v_pk text; v_pc text; v_cc text;
begin
  for f in select x.id, x.config from public.erp_fields x
            where x.table_id = p_table and x.type = 'city' and (p_only is null or x.id = any(p_only)) loop
    v_cc := p_cells ->> f.id::text;
    if v_cc is null then continue; end if;
    v_pk := f.config ->> 'province_field_id';
    v_pc := p_cells ->> v_pk;
    if v_pc is null then perform private.erp_invalid('city_needs_province', f.id); end if;
    if not exists (select 1 from public.sales_cities ct where ct.id::text = v_cc and ct.province_code = v_pc) then
      perform private.erp_invalid('bad_city', f.id); end if;
  end loop;
end $$;
revoke all on function private.erp_city_check(uuid, jsonb, uuid[]) from public, anon, authenticated;

create or replace function private.erp_cell(p_field public.erp_fields, p_value jsonb, p_old jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_co uuid := private.erp_company(); v_t text := jsonb_typeof(p_value); v_s text; v_n numeric; v_dec int;
  v_d date; v_c uuid; v_r jsonb; v_out jsonb; e jsonb; v_id text; v_ids text[] := '{}'; v_p uuid;
  v_multi boolean; v_keep text[] := '{}';
begin
  if not p_field.active then perform private.erp_invalid('retired', p_field.id); end if;
  if p_field.type in ('link', 'lookup', 'rollup', 'formula') then perform private.erp_invalid('bad_value', p_field.id); end if;
  if p_field.type in ('auto_number', 'created_at', 'created_by', 'updated_at', 'updated_by') then
    perform private.erp_invalid('bad_value', p_field.id); end if;
  if p_value is null or v_t = 'null' then return null; end if;

  if p_field.type in ('email', 'url', 'phone') then
    if v_t <> 'string' then perform private.erp_invalid('bad_' || p_field.type, p_field.id); end if;
    v_s := regexp_replace(p_value #>> '{}', '^\s+|\s+$', '', 'g');
    if v_s = '' then return null; end if;
    v_s := private.erp_tidy(p_field.type, v_s);
    if v_s is null then perform private.erp_invalid('bad_' || p_field.type, p_field.id); end if;
    return to_jsonb(v_s);

  elsif p_field.type = 'province' then
    if v_t <> 'string' then perform private.erp_invalid('bad_value', p_field.id); end if;
    if not exists (select 1 from public.iran_provinces pv where pv.code = p_value #>> '{}') then
      perform private.erp_invalid('bad_option', p_field.id); end if;
    return p_value;

  elsif p_field.type = 'city' then
    if v_t <> 'string' then perform private.erp_invalid('bad_value', p_field.id); end if;
    begin v_c := (p_value #>> '{}')::uuid;
    exception when invalid_text_representation then perform private.erp_invalid('bad_city', p_field.id); end;
    -- a hidden city is accepted only when it is already the cell's value
    if not exists (select 1 from public.sales_cities ct where ct.id = v_c and ct.company_id = v_co
                    and (ct.active or to_jsonb(ct.id::text) = p_old)) then
      perform private.erp_invalid('bad_city', p_field.id); end if;
    return to_jsonb(v_c::text);

  elsif p_field.type = 'percent' then
    if v_t <> 'number' then perform private.erp_invalid('bad_percent', p_field.id); end if;
    v_n := (p_value #>> '{}')::numeric;
    if abs(v_n) >= 1e15 then perform private.erp_invalid('bad_percent', p_field.id); end if;
    return to_jsonb(trim_scale(round(v_n, 6)));

  elsif p_field.type = 'duration' then
    if v_t <> 'number' then perform private.erp_invalid('bad_duration', p_field.id); end if;
    v_n := (p_value #>> '{}')::numeric;
    if v_n <> trunc(v_n) or v_n < 0 or v_n > 599999 then perform private.erp_invalid('bad_duration', p_field.id); end if;
    return to_jsonb(v_n::bigint);

  elsif p_field.type = 'rating' then
    if v_t <> 'number' then perform private.erp_invalid('bad_rating', p_field.id); end if;
    v_n := (p_value #>> '{}')::numeric;
    if v_n <> trunc(v_n) or v_n < 1 or v_n > coalesce((p_field.config->>'max')::int, 5) then
      perform private.erp_invalid('bad_rating', p_field.id); end if;
    return to_jsonb(v_n::bigint);

  elsif p_field.type in ('text', 'long_text') then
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
    v_multi := coalesce((p_field.config->>'multiple')::boolean, false);
    if v_t not in ('string', 'array') then perform private.erp_invalid('bad_value', p_field.id); end if;
    -- people already in the old cell (either shape) stay even when they turned inactive
    if p_old is not null and jsonb_typeof(p_old) in ('string', 'array') then
      select coalesce(array_agg(x.v), '{}') into v_keep
        from jsonb_array_elements_text(case jsonb_typeof(p_old) when 'array' then p_old else jsonb_build_array(p_old) end) x(v);
    end if;
    if v_t = 'string' then
      v_ids := array[p_value #>> '{}'];
    else
      if exists (select 1 from jsonb_array_elements(p_value) x where jsonb_typeof(x) <> 'string') then
        perform private.erp_invalid('bad_value', p_field.id); end if;
      select coalesce(array_agg(x.v order by x.o), '{}') into v_ids
        from jsonb_array_elements_text(p_value) with ordinality x(v, o);
      if (select count(distinct v) from unnest(v_ids) v) <> coalesce(array_length(v_ids, 1), 0) then
        perform private.erp_invalid('bad_value', p_field.id); end if;
      if coalesce(array_length(v_ids, 1), 0) > 50 then perform private.erp_invalid('too_many_people', p_field.id); end if;
      if coalesce(array_length(v_ids, 1), 0) = 0 then return null; end if;
      if not v_multi and array_length(v_ids, 1) > 1 then perform private.erp_invalid('person_single', p_field.id); end if;
    end if;
    foreach v_id in array v_ids loop
      begin v_p := v_id::uuid;
      exception when invalid_text_representation then perform private.erp_invalid('bad_person', p_field.id); end;
      if not (v_p::text = any(v_keep))
         and (not exists (select 1 from public.profiles pr where pr.id = v_p and pr.company_id = v_co and pr.active)
              or private.is_test_account(v_p)) then
        perform private.erp_invalid('bad_person', p_field.id); end if;
      v_ids := array_replace(v_ids, v_id, v_p::text);
    end loop;
    if (select count(distinct v) from unnest(v_ids) v) <> array_length(v_ids, 1) then
      perform private.erp_invalid('bad_value', p_field.id); end if;
    if v_multi then return to_jsonb(v_ids); end if;
    return to_jsonb(v_ids[1]);
  end if;
  perform private.erp_invalid('bad_value', p_field.id);
  return null;
end; $_$;


create or replace function private.erp_row_create(p_table uuid, p_id uuid, p_cells jsonb, p_client_op uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_res jsonb; v_tbl public.erp_tables; v_id uuid; v_f public.erp_fields;
  v_key text; v_val jsonb; v_new jsonb; v_cells jsonb := '{}'; v_no bigint; v_row public.erp_rows; v_out jsonb;
  v_tabs uuid[] := '{}'; v_tid uuid; v_ids uuid[] := '{}'; v_e jsonb;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  p_cells := coalesce(p_cells, '{}'::jsonb);
  if jsonb_typeof(p_cells) <> 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    -- keys -> fields; lookup / rollup values are never written
    for v_key in select k.key from jsonb_each(p_cells) k loop
      begin
        select * into v_f from public.erp_fields f where f.id = v_key::uuid and f.table_id = p_table;
      exception when invalid_text_representation then
        perform private.erp_invalid('bad_value');
      end;
      if not found or v_f.type in ('lookup', 'rollup') then perform private.erp_invalid('bad_value'); end if;
      if v_f.type = 'link' then v_tabs := v_tabs || (v_f.config->>'target_table_id')::uuid; end if;
    end loop;
    -- table locks in one uuid order: own table for no key update (it bumps auto_seq), link targets for share
    for v_tid in select distinct x from unnest(array[p_table] || v_tabs) x order by x loop
      if v_tid = p_table then
        select * into v_tbl from public.erp_tables where id = p_table and company_id = v_co for no key update;
        if not found then raise exception 'erp: forbidden' using errcode = '42501'; end if;
      else
        perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co for share;
      end if;
    end loop;
    v_res := private.erp_op_get(p_client_op);
    if v_res is not null then return v_res; end if;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    v_id := coalesce(p_id, gen_random_uuid());
    if exists (select 1 from public.erp_rows r where r.id = v_id) then perform private.erp_invalid('bad_value'); end if;
    for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
      select * into v_f from public.erp_fields f where f.id = v_key::uuid and f.table_id = p_table;
      if v_f.type = 'link' then continue; end if;
      v_new := private.erp_cell(v_f, v_val);
      if v_new is not null then v_cells := v_cells || jsonb_build_object(v_key, v_new); end if;
    end loop;
    -- defaults (FR-104): each active field with a default whose key is absent from the sent cells; a sent null wins
    for v_f in select x.* from public.erp_fields x
                where x.table_id = p_table and x.active and x.config ? 'default'
                  and x.type in ('single_select', 'multi_select', 'checkbox') order by x.position, x.id loop
      if p_cells ? v_f.id::text then continue; end if;
      v_new := case v_f.type
        when 'checkbox' then 'true'::jsonb
        when 'single_select' then
          (select to_jsonb(o ->> 'id') from jsonb_array_elements(coalesce(v_f.config -> 'options', '[]'::jsonb)) o
            where o ->> 'id' = v_f.config ->> 'default' and (o ->> 'active')::boolean)
        else
          (select jsonb_agg(d.v order by d.ord) from jsonb_array_elements(coalesce(v_f.config -> 'default', '[]'::jsonb)) with ordinality d(v, ord)
            where exists (select 1 from jsonb_array_elements(coalesce(v_f.config -> 'options', '[]'::jsonb)) o
                           where o ->> 'id' = d.v #>> '{}' and (o ->> 'active')::boolean))
        end;
      if v_new is not null then v_cells := v_cells || jsonb_build_object(v_f.id::text, v_new); end if;
    end loop;
    perform private.erp_city_check(p_table, v_cells, null);
    if exists (select 1 from public.erp_fields f where f.table_id = p_table and f.type = 'auto_number') then
      update public.erp_tables set auto_seq = auto_seq + 1 where id = p_table returning auto_seq into v_no;
    end if;
    insert into public.erp_rows(id, company_id, table_id, cells, version, auto_no, created_by, updated_by)
      values (v_id, v_co, p_table, v_cells, 1, v_no, auth.uid(), auth.uid()) returning * into v_row;
    perform private.erp_log('row', v_id, p_table, v_id, null, 'create', 1, null, v_cells, p_client_op);
    -- links: lock every requested row in one uuid order, then write the edges
    if v_tabs <> '{}' then
      for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
        select * into v_f from public.erp_fields f where f.id = v_key::uuid;
        if v_f.type = 'link' then v_ids := v_ids || private.erp_link_touch(v_f, v_id, v_val); end if;
      end loop;
      perform 1 from (select id from public.erp_rows where id = any(v_ids) order by id for update) l;
      for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
        select * into v_f from public.erp_fields f where f.id = v_key::uuid;
        if v_f.type <> 'link' then continue; end if;
        v_e := private.erp_link_set(v_f, v_id, v_val, p_client_op);
        if v_e is not null then
          perform private.erp_log('row', v_id, p_table, v_id, v_f.id, 'update', 1,
            nullif(v_e->'o', 'null'::jsonb), nullif(v_e->'n', 'null'::jsonb), p_client_op);
        end if;
      end loop;
    end if;
    v_out := private.erp_row_out(v_row);
    perform private.erp_op_put(p_client_op, 'create_row', v_out);
    return v_out;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  when deadlock_detected then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
  end;
end; $$;


create or replace function private.erp_row_save(p_row uuid, p_base_version integer, p_schema_version integer, p_cells jsonb, p_client_op uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_res jsonb; v_table uuid; v_tbl public.erp_tables; v_row public.erp_rows;
  v_key text; v_val jsonb; v_f public.erp_fields; v_fid uuid; v_keys uuid[] := '{}'; v_new jsonb; v_old jsonb;
  v_cells jsonb; v_changed jsonb := '[]'; v_conf jsonb; v_out jsonb; e jsonb;
  v_tabs uuid[] := '{}'; v_ids uuid[]; v_ftype text; v_cityf uuid[]; v_ck text; v_pk text;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select r.table_id into v_table from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if p_base_version is null or p_schema_version is null or jsonb_typeof(p_cells) is distinct from 'object' then
    perform private.erp_invalid('bad_value'); end if;
  begin
    -- keys must be fields of this table; lookup / rollup values are never written
    v_ids := array[p_row];
    for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
      begin v_fid := v_key::uuid;
      exception when invalid_text_representation then perform private.erp_invalid('bad_value'); end;
      select * into v_f from public.erp_fields f where f.id = v_fid and f.table_id = v_table;
      if not found then perform private.erp_invalid('bad_value', v_fid); end if;
      if v_f.type in ('lookup', 'rollup') then perform private.erp_invalid('bad_value', v_fid); end if;
      v_keys := v_keys || v_fid;
      if v_f.type = 'link' then
        v_tabs := v_tabs || (v_f.config->>'target_table_id')::uuid;
      end if;
    end loop;
    -- table locks, one uuid order (all share)
    perform private.erp_lock_tables(null, array[v_table] || v_tabs);
    select * into v_tbl from public.erp_tables where id = v_table;
    -- row locks: the saved row and every other-side row that gains or loses an edge, one uuid order
    for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
      select * into v_f from public.erp_fields f where f.id = v_key::uuid;
      if v_f.type = 'link' then v_ids := v_ids || private.erp_link_touch(v_f, p_row, v_val); end if;
    end loop;
    perform 1 from (select id from public.erp_rows where id = any(v_ids) order by id for update) l;
    select * into v_row from public.erp_rows where id = p_row;
    v_res := private.erp_op_get(p_client_op);
    if v_res is not null then return v_res; end if;
    if v_row.deleted_at is not null then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    -- 3. schema changed after the client's schema version
    if exists (select 1 from public.erp_changes c
                where c.entity = 'field' and c.table_id = v_table and c.field_id = any(v_keys)
                  and c.op in ('retire', 'type') and c.row_version > p_schema_version) then
      raise exception 'erp: conflict' using errcode = 'PT409',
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
      raise exception 'erp: conflict' using errcode = 'PT409',
        detail = jsonb_build_object('reason', 'cell', 'conflicts', v_conf)::text;
    end if;
    -- 5. normalise; keep only real changes
    v_cells := v_row.cells;
    for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
      select * into v_f from public.erp_fields f where f.id = v_key::uuid;
      if v_f.type = 'link' then
        e := private.erp_link_set(v_f, p_row, v_val, p_client_op);
        if e is not null then v_changed := v_changed || jsonb_build_array(e); end if;
        continue;
      end if;
      v_new := private.erp_cell(v_f, v_val, v_row.cells -> v_key);
      v_old := v_row.cells -> v_key;
      if v_new is not distinct from v_old then continue; end if;
      -- a number saved again with dashes only is not a change (old values stay as they were typed)
      if v_f.type = 'phone' and v_new is not null and jsonb_typeof(v_old) = 'string'
         and v_new = to_jsonb(private.erp_phone_format(v_old #>> '{}')) then continue; end if;
      v_cells := case when v_new is null then v_cells - v_key else v_cells || jsonb_build_object(v_key, v_new) end;
      v_changed := v_changed || jsonb_build_array(jsonb_build_object('f', v_key, 'o', v_old, 'n', v_new));
    end loop;
    -- places (FR-104): a changed province clears the cities that follow it (logged, never a conflict of its own);
    -- then every sent city, and every city whose province changed, must still fit its province
    v_cityf := '{}';
    for v_f in select x.* from public.erp_fields x where x.table_id = v_table and x.type = 'city' order by x.position, x.id loop
      v_ck := v_f.id::text; v_pk := v_f.config ->> 'province_field_id';
      if (v_cells -> v_pk) is distinct from (v_row.cells -> v_pk) then
        if not (p_cells ? v_ck) and v_cells ? v_ck then
          v_changed := v_changed || jsonb_build_array(jsonb_build_object('f', v_ck, 'o', v_cells -> v_ck, 'n', null));
          v_cells := v_cells - v_ck;
        end if;
        v_cityf := v_cityf || v_f.id;
      elsif p_cells ? v_ck then
        v_cityf := v_cityf || v_f.id;
      end if;
    end loop;
    if coalesce(array_length(v_cityf, 1), 0) > 0 then perform private.erp_city_check(v_table, v_cells, v_cityf); end if;
    if jsonb_array_length(v_changed) = 0 then
      v_out := private.erp_row_out(v_row);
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
    v_out := private.erp_row_out(v_row);
    perform private.erp_op_put(p_client_op, 'save_row', v_out);
    return v_out;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  when deadlock_detected then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
  end;
end; $$;


create or replace function private.erp_query_where(p_table uuid, p_filter jsonb) RETURNS text
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_mode text := 'and'; v_conds jsonb; cd jsonb; v_f public.erp_fields; v_op text; v_val jsonb; v_c text; v_ops text[];
  v_kind text; v_frag text; v_parts text[] := '{}'; v_txt text; v_arr text; v_d date; v_s text; v_cmp text;
  v_me uuid := auth.uid(); v_n int; v_lk uuid; v_kc text; v_oc text; v_k text;
begin
  if p_filter is null then return 'true'; end if;
  if jsonb_typeof(p_filter) <> 'object' then perform private.erp_invalid('bad_query'); end if;
  if p_filter ? 'mode' then v_mode := p_filter->>'mode'; end if;
  if jsonb_typeof(p_filter->'mode') is distinct from 'string' and p_filter ? 'mode' then
    perform private.erp_invalid('bad_query'); end if;
  if v_mode not in ('and', 'or') then perform private.erp_invalid('bad_query'); end if;
  v_conds := coalesce(p_filter->'conds', '[]'::jsonb);
  if jsonb_typeof(v_conds) <> 'array' or jsonb_array_length(v_conds) > 20 then perform private.erp_invalid('bad_query'); end if;
  for cd in select x from jsonb_array_elements(v_conds) x loop
    if jsonb_typeof(cd) <> 'object' then perform private.erp_invalid('bad_query'); end if;
    v_f := private.erp_query_field(p_table, cd->'field');
    if jsonb_typeof(cd->'op') is distinct from 'string' then perform private.erp_invalid('bad_query'); end if;
    v_op := cd->>'op';
    v_val := cd->'value';
    if v_f.type = 'link' then
      -- link fields: empty / not_empty / any_of (1-100 row ids) over the live edges on this field's side
      if v_op not in ('empty', 'not_empty', 'any_of') then perform private.erp_invalid('bad_query', v_f.id); end if;
      if coalesce((v_f.config->>'owner')::boolean, false) then
        v_lk := v_f.id; v_kc := 'from_row'; v_oc := 'to_row';
      else
        v_lk := (v_f.config->>'reverse_field_id')::uuid; v_kc := 'to_row'; v_oc := 'from_row';
      end if;
      v_s := '';
      if v_op = 'any_of' then
        if jsonb_typeof(v_val) is distinct from 'array' then perform private.erp_invalid('bad_query', v_f.id); end if;
        v_n := jsonb_array_length(v_val);
        if v_n < 1 or v_n > 100
           or exists (select 1 from jsonb_array_elements(v_val) x where jsonb_typeof(x) <> 'string'
                        or (x #>> '{}') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') then
          perform private.erp_invalid('bad_query', v_f.id); end if;
        v_s := format(' and l.%s = any(%L::uuid[])', v_oc, (select array_agg(x #>> '{}')::text from jsonb_array_elements(v_val) x));
      end if;
      v_parts := v_parts || format('(%sexists (select 1 from public.erp_links l where l.field_id = %L and l.%s = r.id and l.deleted_at is null%s))',
        case when v_op = 'empty' then 'not ' else '' end, v_lk::text, v_kc, v_s);
      continue;
    end if;
    v_ops := case v_f.type
      when 'text' then array['contains','not_contains','is','is_not','empty','not_empty']
      when 'long_text' then array['contains','not_contains','is','is_not','empty','not_empty']
      when 'number' then array['eq','ne','lt','lte','gt','gte','empty','not_empty']
      when 'money' then array['eq','ne','lt','lte','gt','gte','empty','not_empty']
      when 'auto_number' then array['eq','ne','lt','lte','gt','gte']
      when 'date' then array['is','before','after','on_or_before','on_or_after','empty','not_empty']
      when 'single_select' then array['any_of','none_of','empty','not_empty']
      when 'multi_select' then array['any_of','all_of','none_of','empty','not_empty']
      when 'checkbox' then array['checked','not_checked']
      when 'person' then case when coalesce(v_f.config->>'multiple', 'false') = 'true'
                              then array['any_of','all_of','none_of','me','empty','not_empty']
                              else array['any_of','none_of','me','empty','not_empty'] end
      when 'currency' then array['any_of','empty']
      when 'province' then array['any_of','none_of','empty','not_empty']
      when 'city' then array['any_of','none_of','empty','not_empty']
      when 'email' then array['contains','not_contains','is','is_not','empty','not_empty']
      when 'url' then array['contains','not_contains','is','is_not','empty','not_empty']
      when 'phone' then array['contains','not_contains','is','is_not','empty','not_empty']
      when 'percent' then array['eq','ne','lt','lte','gt','gte','empty','not_empty']
      when 'duration' then array['eq','ne','lt','lte','gt','gte','empty','not_empty']
      when 'rating' then array['eq','ne','lt','lte','gt','gte','empty','not_empty']
      when 'created_at' then array['is','before','after','on_or_before','on_or_after']
      when 'updated_at' then array['is','before','after','on_or_before','on_or_after']
      when 'created_by' then array['any_of','none_of','me','empty','not_empty']
      when 'updated_by' then array['any_of','none_of','me','empty','not_empty']
    end;
    if v_ops is null then perform private.erp_invalid('bad_query', v_f.id); end if;
    if not (v_op = any(v_ops)) then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_c := case when v_f.type in ('created_by', 'updated_by') then 'r.' || v_f.type
                else format('(r.cells -> %L)', v_f.id::text) end;
    if v_op in ('empty', 'not_empty', 'checked', 'not_checked', 'me') then
      v_kind := 'none';
    elsif v_f.type in ('text', 'long_text', 'email', 'url', 'phone') then v_kind := 'text';
    elsif v_f.type in ('number', 'money', 'auto_number', 'percent', 'duration', 'rating') then v_kind := 'num';
    elsif v_f.type in ('date', 'created_at', 'updated_at') then v_kind := 'date';
    else v_kind := 'list'; end if;

    if v_kind = 'text' then
      if jsonb_typeof(v_val) is distinct from 'string' or char_length(v_val #>> '{}') > 10000 then
        perform private.erp_invalid('bad_query', v_f.id); end if;
      v_s := v_val #>> '{}';
    elsif v_kind = 'num' then
      if jsonb_typeof(v_val) is distinct from 'number' then perform private.erp_invalid('bad_query', v_f.id); end if;
    elsif v_kind = 'date' then
      if jsonb_typeof(v_val) is distinct from 'string' or (v_val #>> '{}') !~ '^\d{4}-\d{2}-\d{2}$' then
        perform private.erp_invalid('bad_query', v_f.id); end if;
      begin v_d := (v_val #>> '{}')::date;
      exception when datetime_field_overflow or invalid_datetime_format then
        perform private.erp_invalid('bad_query', v_f.id); end;
      if to_char(v_d, 'YYYY-MM-DD') <> (v_val #>> '{}') then perform private.erp_invalid('bad_query', v_f.id); end if;
    elsif v_kind = 'list' then
      if jsonb_typeof(v_val) is distinct from 'array' then perform private.erp_invalid('bad_query', v_f.id); end if;
      v_n := jsonb_array_length(v_val);
      if v_n < 1 or v_n > 500
         or exists (select 1 from jsonb_array_elements(v_val) x where jsonb_typeof(x) <> 'string') then
        perform private.erp_invalid('bad_query', v_f.id); end if;
    end if;
    v_frag := null;
    if v_kind = 'none' then
      v_frag := case v_op
        when 'empty' then format('%s is null', v_c)
        when 'not_empty' then format('%s is not null', v_c)
        when 'checked' then format('%s is not null', v_c)
        when 'not_checked' then format('%s is null', v_c)
        when 'me' then case when v_f.type in ('created_by', 'updated_by') then format('(%s = %L::uuid)', v_c, v_me::text)
                            else format('(%s ? %L)', v_c, v_me::text) end
      end;
    elsif v_kind = 'text' then
      v_txt := replace(replace(replace(v_s, chr(92), chr(92) || chr(92)), '%', chr(92) || '%'), '_', chr(92) || '_');
      if v_f.type = 'phone'
         and char_length(regexp_replace(translate(v_s, '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789'), '[^0-9]', '', 'g')) >= 3
         and translate(v_s, '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789') ~ '^[0-9 +()-]+$' then
        -- digits only: compared as the phone key, so 0912... finds +98912... (FR-104)
        v_k := private.erp_phone_key(v_s);
        v_txt := replace(replace(replace(v_k, chr(92), chr(92) || chr(92)), '%', chr(92) || '%'), '_', chr(92) || '_');
        v_frag := case v_op
          when 'contains' then format('(private.erp_phone_key(%s #>> ''{}'') like %L escape %L)', v_c, '%' || v_txt || '%', chr(92))
          when 'not_contains' then format('(%s is null or not (private.erp_phone_key(%s #>> ''{}'') like %L escape %L))', v_c, v_c, '%' || v_txt || '%', chr(92))
          when 'is' then format('(private.erp_phone_key(%s #>> ''{}'') = %L)', v_c, v_k)
          when 'is_not' then format('(%s is null or private.erp_phone_key(%s #>> ''{}'') <> %L)', v_c, v_c, v_k)
        end;
      else
      v_frag := case v_op
        when 'contains' then format('((%s #>> ''{}'') ilike %L escape %L)', v_c, '%' || v_txt || '%', chr(92))
        when 'not_contains' then format('(%s is null or not ((%s #>> ''{}'') ilike %L escape %L))', v_c, v_c, '%' || v_txt || '%', chr(92))
        when 'is' then format('((%s #>> ''{}'') = %L)', v_c, v_s)
        when 'is_not' then format('(%s is null or (%s #>> ''{}'') <> %L)', v_c, v_c, v_s)
      end;
      end if;
    elsif v_kind = 'num' then
      v_cmp := case v_op when 'eq' then '=' when 'ne' then '<>' when 'lt' then '<' when 'lte' then '<='
                         when 'gt' then '>' else '>=' end;
      v_frag := format('(%s %s %L::numeric)',
        case when v_f.type = 'auto_number' then 'r.auto_no'
             when v_f.type = 'percent' then format('((case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end) * 100)', v_c, v_c)
             else format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c) end,
        v_cmp, v_val #>> '{}');
    elsif v_kind = 'date' then
      v_cmp := case v_op when 'is' then '=' when 'before' then '<' when 'after' then '>'
                         when 'on_or_before' then '<=' else '>=' end;
      if v_f.type in ('created_at', 'updated_at') then
        v_frag := format('((r.%I at time zone interval ''+03:30'')::date %s %L::date)', v_f.type, v_cmp, v_val #>> '{}');
      else
        v_frag := format('((%s #>> ''{}'') %s %L)', v_c, v_cmp, v_val #>> '{}');
      end if;
    else
      v_arr := format('%L::text[]', (select array_agg(x #>> '{}')::text from jsonb_array_elements(v_val) x));
      if v_f.type = 'currency' then v_c := format('(%s -> ''c'')', v_c); end if;
      if v_f.type in ('created_by', 'updated_by') then
        v_frag := case v_op
          when 'any_of' then format('(%s::text = any(%s))', v_c, v_arr)
          when 'none_of' then format('(%s is null or not (%s::text = any(%s)))', v_c, v_c, v_arr)
        end;
      else
      v_frag := case v_op
        when 'any_of' then format('(%s ?| %s)', v_c, v_arr)
        when 'all_of' then format('(%s ?& %s)', v_c, v_arr)
        when 'none_of' then format('(%s is null or not (%s ?| %s))', v_c, v_c, v_arr)
      end;
      end if;
    end if;
    if v_frag is null then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_parts := v_parts || ('(' || v_frag || ')');
  end loop;
  if coalesce(array_length(v_parts, 1), 0) = 0 then return 'true'; end if;
  return '(' || array_to_string(v_parts, case v_mode when 'or' then ' or ' else ' and ' end) || ')';
end; $_$;


create or replace function private.erp_query_order(p_table uuid, p_sort jsonb) RETURNS text
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  s jsonb; v_f public.erp_fields; v_dir text; v_c text; v_k text; v_e text; v_ids text[]; v_arr text;
  v_parts text[] := '{}';
begin
  if p_sort is null then return ''; end if;
  if jsonb_typeof(p_sort) <> 'array' or jsonb_array_length(p_sort) > 3 then perform private.erp_invalid('bad_query'); end if;
  for s in select x from jsonb_array_elements(p_sort) x loop
    if jsonb_typeof(s) <> 'object' then perform private.erp_invalid('bad_query'); end if;
    v_f := private.erp_query_field(p_table, s->'field');
    if v_f.type = 'link' then perform private.erp_invalid('bad_query', v_f.id); end if;
    if jsonb_typeof(s->'dir') is distinct from 'string' or s->>'dir' not in ('asc', 'desc') then
      perform private.erp_invalid('bad_query'); end if;
    v_dir := s->>'dir';
    v_k := format('%L', v_f.id::text);
    v_c := format('(r.cells -> %s)', v_k);
    select coalesce(array_agg(o->>'id' order by ord), '{}') into v_ids
      from jsonb_array_elements(coalesce(v_f.config->'options', '[]'::jsonb)) with ordinality t(o, ord);
    v_arr := format('%L::text[]', v_ids::text);
    v_e := case v_f.type
      when 'text' then format('((r.cells ->> %s) collate "fa-IR-x-icu")', v_k)
      when 'long_text' then format('((r.cells ->> %s) collate "fa-IR-x-icu")', v_k)
      when 'number' then format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c)
      when 'money' then format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c)
      when 'auto_number' then 'r.auto_no'
      when 'email' then format('((r.cells ->> %s) collate "fa-IR-x-icu")', v_k)
      when 'url' then format('((r.cells ->> %s) collate "fa-IR-x-icu")', v_k)
      when 'phone' then format('((r.cells ->> %s) collate "fa-IR-x-icu")', v_k)
      when 'percent' then format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c)
      when 'duration' then format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c)
      when 'rating' then format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c)
      when 'created_at' then 'r.created_at'
      when 'updated_at' then 'r.updated_at'
      when 'created_by' then '(select p.full_name collate "fa-IR-x-icu" from public.profiles p where p.id = r.created_by)'
      when 'updated_by' then '(select p.full_name collate "fa-IR-x-icu" from public.profiles p where p.id = r.updated_by)'
      when 'date' then format('((r.cells ->> %s) collate "C")', v_k)
      when 'single_select' then format('array_position(%s, r.cells ->> %s)', v_arr, v_k)
      when 'multi_select' then format('array_position(%s, %s ->> 0)', v_arr, v_c)
      when 'checkbox' then format('(case when %s is not null then 0 else 1 end)', v_c)
      when 'person' then format('(select p.full_name collate "fa-IR-x-icu" from public.profiles p where p.id::text = (case jsonb_typeof(r.cells -> %s) when ''array'' then r.cells -> %s ->> 0 else r.cells ->> %s end))', v_k, v_k, v_k)
      when 'province' then format('(select pv.name_fa collate "fa-IR-x-icu" from public.iran_provinces pv where pv.code = r.cells ->> %s)', v_k)
      when 'city' then format('(select ct.name_fa collate "fa-IR-x-icu" from public.sales_cities ct where ct.id::text = r.cells ->> %s)', v_k)
      when 'currency' then format('(select cu.position from public.erp_currencies cu where cu.company_id = %L and cu.id::text = (%s ->> ''c''))',
        v_f.company_id::text, v_c)
    end;
    if v_e is null then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_parts := v_parts || (v_e || ' ' || v_dir || ' nulls last');
  end loop;
  return array_to_string(v_parts, ', ');
end; $$;


create or replace function private.erp_query_search(p_table uuid, p_search text) RETURNS text
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare v_s text := lower(btrim(coalesce(p_search, ''))); f record; v_ids text[]; v_parts text[] := '{}';
begin
  if v_s = '' then return 'true'; end if;
  v_parts := v_parts || format('strpos(r.auto_no::text, %L) > 0', v_s);
  for f in select * from public.erp_fields x where x.table_id = p_table and x.active loop
    if f.type in ('text', 'long_text', 'email', 'url', 'phone') then
      if f.type = 'phone'
         and char_length(regexp_replace(translate(v_s, '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789'), '[^0-9]', '', 'g')) >= 3
         and translate(v_s, '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789') ~ '^[0-9 +()-]+$' then
        -- digits only: compared as the phone key (FR-104)
        v_parts := v_parts || format('strpos(private.erp_phone_key(r.cells ->> %L), %L) > 0', f.id::text, private.erp_phone_key(v_s));
      else
        v_parts := v_parts || format('strpos(lower(r.cells ->> %L), %L) > 0', f.id::text, v_s);
        if f.type = 'phone' then
          v_parts := v_parts || format('strpos(lower(r.cells ->> %L), %L) > 0', f.id::text,
            translate(v_s, '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789'));
        end if;
      end if;
    elsif f.type = 'province' then
      v_parts := v_parts || format('exists (select 1 from public.iran_provinces pv where pv.code = r.cells ->> %L and (strpos(lower(pv.name_fa), %L) > 0 or strpos(lower(pv.name_en), %L) > 0))',
        f.id::text, v_s, v_s);
    elsif f.type = 'city' then
      v_parts := v_parts || format('exists (select 1 from public.sales_cities ct where ct.id::text = r.cells ->> %L and (strpos(lower(ct.name_fa), %L) > 0 or strpos(lower(coalesce(ct.name_en, '''')), %L) > 0))',
        f.id::text, v_s, v_s);
    elsif f.type in ('single_select', 'multi_select') then
      select array_agg(o->>'id') into v_ids
        from jsonb_array_elements(coalesce(f.config->'options', '[]'::jsonb)) o
       where strpos(lower(coalesce(o->>'name_fa', '')), v_s) > 0 or strpos(lower(coalesce(o->>'name_en', '')), v_s) > 0;
      if v_ids is not null then
        v_parts := v_parts || format('(r.cells -> %L) ?| %L::text[]', f.id::text, v_ids::text);
      end if;
    elsif f.type = 'person' then
      v_parts := v_parts || format('exists (select 1 from jsonb_array_elements_text(case jsonb_typeof(r.cells -> %2$L) when ''array'' then r.cells -> %2$L when ''string'' then jsonb_build_array(r.cells -> %2$L) else ''[]''::jsonb end) pe(v) join public.profiles p on p.id::text = pe.v where p.company_id = %1$L and strpos(lower(p.full_name), %3$L) > 0)',
        f.company_id::text, f.id::text, v_s);
    end if;
  end loop;
  return '(' || array_to_string(v_parts, ' or ') || ')';
end; $_$;


create or replace function public.app_erp_save_form(p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_id uuid; v_old public.erp_forms; v_exists boolean;
  v_tid uuid; v_tbl public.erp_tables; v_fa text; v_en text; v_ifa text; v_ien text; v_kind text; v_items jsonb;
  v_pos int; v_ver int; v_oldj jsonb; v_new jsonb; v_content boolean; v_cf public.erp_fields;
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
    v_fa := case when p ? 'name_fa' then nullif(btrim(coalesce(p->>'name_fa', '')), '') else v_old.name_fa end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    v_ifa := case when p ? 'intro_fa' then nullif(btrim(coalesce(p->>'intro_fa', '')), '') else v_old.intro_fa end;
    v_ien := case when p ? 'intro_en' then nullif(btrim(coalesce(p->>'intro_en', '')), '') else v_old.intro_en end;
    if v_en is null then perform private.erp_invalid('name_required'); end if;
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
    -- places (FR-104): a create form holding a City holds its Province; an update form holding a Province holds every City after it
    if p ? 'items' or p ? 'kind' then
      if v_kind = 'create' then
        for v_cf in select f.* from public.erp_fields f
                     where f.table_id = v_tid and f.type = 'city' and f.active
                       and exists (select 1 from jsonb_array_elements(v_items) i where i ->> 't' = 'field' and i ->> 'field_id' = f.id::text)
                       and not exists (select 1 from jsonb_array_elements(v_items) i
                                        where i ->> 't' = 'field' and i ->> 'field_id' = f.config ->> 'province_field_id')
                     order by f.position, f.id loop
          perform private.erp_invalid('form_needs_province', v_cf.id, null, array[(
            select coalesce(pf.name_fa, pf.name_en) from public.erp_fields pf where pf.id = (v_cf.config ->> 'province_field_id')::uuid)]);
        end loop;
      else
        for v_cf in select pf.* from public.erp_fields pf
                     where pf.table_id = v_tid and pf.type = 'province' and pf.active
                       and exists (select 1 from jsonb_array_elements(v_items) i where i ->> 't' = 'field' and i ->> 'field_id' = pf.id::text)
                       and exists (select 1 from public.erp_fields c
                                    where c.table_id = v_tid and c.type = 'city' and c.active and c.config ->> 'province_field_id' = pf.id::text
                                      and not exists (select 1 from jsonb_array_elements(v_items) i
                                                       where i ->> 't' = 'field' and i ->> 'field_id' = c.id::text))
                     order by pf.position, pf.id loop
          perform private.erp_invalid('form_needs_city', v_cf.id, null, (
            select array_agg(coalesce(c.name_fa, c.name_en) order by c.position, c.id) from public.erp_fields c
             where c.table_id = v_tid and c.type = 'city' and c.active and c.config ->> 'province_field_id' = v_cf.id::text
               and not exists (select 1 from jsonb_array_elements(v_items) i
                                where i ->> 't' = 'field' and i ->> 'field_id' = c.id::text)));
        end loop;
      end if;
    end if;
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


