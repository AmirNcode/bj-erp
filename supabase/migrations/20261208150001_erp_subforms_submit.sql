-- ERP tables engine (FR-102 g2) Task 2: app_erp_submit_form with p_new (new linked rows created inline).
-- The 7-argument function is dropped (no ERP code is live yet) and the 8-argument one created.

-- Adds keys to an error detail (text of a JSON object, or null / not JSON) and returns the new detail text.
create function private.erp_detail_add(p_detail text, p_add jsonb) returns text
  language plpgsql immutable set search_path to '' as $$
declare v jsonb;
begin
  begin
    v := p_detail::jsonb;
  exception when others then v := null; end;
  if jsonb_typeof(v) = 'object' then return (v || p_add)::text; end if;
  return p_add::text;
end; $$;

-- 22023 refusal about one new row: reason, optional field, and the new row's client id.
create function private.erp_invalid_row(p_reason text, p_field uuid, p_row uuid) returns void
  language plpgsql set search_path to '' as $$
begin
  raise exception 'erp: invalid input' using errcode = '22023',
    detail = jsonb_strip_nulls(jsonb_build_object('reason', p_reason, 'field_id', p_field, 'new_row', p_row))::text;
end; $$;

-- Forms rule 2: the keys of a submitted cell object against the form's items; returns the cells minus retired keys.
create function private.erp_form_cells(p_form public.erp_forms, p_cells jsonb, p_edit boolean) returns jsonb
  language plpgsql security definer set search_path to '' as $$
declare v_key text; v_fid uuid; v_fld public.erp_fields; v_cells jsonb := p_cells;
begin
  if jsonb_typeof(p_cells) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  for v_key in select k.key from jsonb_each(p_cells) k loop
    begin v_fid := v_key::uuid;
    exception when invalid_text_representation then perform private.erp_invalid('bad_value'); end;
    if not exists (select 1 from jsonb_array_elements(p_form.items) e where e ->> 't' = 'field' and e ->> 'field_id' = v_key) then
      perform private.erp_invalid('bad_value', v_fid); end if;
    select * into v_fld from public.erp_fields x where x.id = v_fid and x.table_id = p_form.table_id;
    if not found or v_fld.type in ('lookup', 'rollup', 'auto_number') then
      perform private.erp_invalid('bad_value', v_fid); end if;
    if not v_fld.active then v_cells := v_cells - v_key; continue; end if;
    if not p_edit and coalesce(v_fld.config ->> 'assign', '') = 'true' then
      raise exception 'erp: forbidden' using errcode = '42501', detail = jsonb_build_object('field_id', v_fid)::text; end if;
  end loop;
  return v_cells;
end; $$;

revoke all on function private.erp_detail_add(text, jsonb) from public, anon, authenticated;
revoke all on function private.erp_invalid_row(text, uuid, uuid) from public, anon, authenticated;
revoke all on function private.erp_form_cells(public.erp_forms, jsonb, boolean) from public, anon, authenticated;

drop function public.app_erp_submit_form(uuid, integer, integer, jsonb, uuid, integer, uuid);

create function public.app_erp_submit_form(p_form uuid, p_form_version integer, p_schema_version integer, p_cells jsonb,
    p_row uuid default null, p_base_version integer default null, p_client_op uuid default null, p_new jsonb default null)
  returns jsonb
  language plpgsql security definer set search_path to '' as $$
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
  if not private.erp_can(v_f.table_id, 'form') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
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
      if not private.erp_can(v_cf.table_id, 'form') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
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
end; $$;

revoke all on function public.app_erp_submit_form(uuid, integer, integer, jsonb, uuid, integer, uuid, jsonb) from public, anon;
grant execute on function public.app_erp_submit_form(uuid, integer, integer, jsonb, uuid, integer, uuid, jsonb) to authenticated;
