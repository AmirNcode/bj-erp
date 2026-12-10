-- FR-102 (g) Task 3: form submit, row pickers, history.
-- Splits app_erp_create_row / app_erp_save_row into private bodies (no behaviour change; the save body keeps a person
-- who turned inactive: erp_cell 3-argument overload), adds erp_row_mine, erp_form_missing, app_erp_submit_form,
-- app_erp_form_rows, app_erp_my_rows, and the form on every app_erp_row_history entry.

create function private.erp_row_create(p_table uuid, p_id uuid, p_cells jsonb, p_client_op uuid) returns jsonb
    language plpgsql security definer set search_path to ''
    as $$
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

create function private.erp_row_save(p_row uuid, p_base_version integer, p_schema_version integer, p_cells jsonb, p_client_op uuid) returns jsonb
    language plpgsql security definer set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_res jsonb; v_table uuid; v_tbl public.erp_tables; v_row public.erp_rows;
  v_key text; v_val jsonb; v_f public.erp_fields; v_fid uuid; v_keys uuid[] := '{}'; v_new jsonb; v_old jsonb;
  v_cells jsonb; v_changed jsonb := '[]'; v_conf jsonb; v_out jsonb; e jsonb;
  v_tabs uuid[] := '{}'; v_ids uuid[]; v_ftype text;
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
      v_cells := case when v_new is null then v_cells - v_key else v_cells || jsonb_build_object(v_key, v_new) end;
      v_changed := v_changed || jsonb_build_array(jsonb_build_object('f', v_key, 'o', v_old, 'n', v_new));
    end loop;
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

revoke all on function private.erp_row_create(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
revoke all on function private.erp_row_save(uuid, integer, integer, jsonb, uuid) from public, anon, authenticated;

create or replace function public.app_erp_create_row(p_table uuid, p_id uuid default null::uuid, p_cells jsonb default '{}'::jsonb, p_client_op uuid default null::uuid) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
begin
  if private.erp_company() is null or not private.erp_can(p_table, 'edit') then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  return private.erp_row_create(p_table, p_id, p_cells, p_client_op);
end; $$;

create or replace function public.app_erp_save_row(p_row uuid, p_base_version integer, p_schema_version integer, p_cells jsonb, p_client_op uuid default null::uuid) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_table uuid;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select r.table_id into v_table from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can(v_table, 'edit') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  return private.erp_row_save(p_row, p_base_version, p_schema_version, p_cells, p_client_op);
end; $$;

-- A row is "mine" when I created it or I am in an assignment person field of it (Task 1: erp_is_assigned).
create function private.erp_row_mine(p_row uuid, p_uid uuid) returns boolean
    language sql stable security definer
    set search_path to ''
    as $$
  select exists (select 1 from public.erp_rows r where r.id = p_row and r.deleted_at is null and r.created_by = p_uid)
      or private.erp_is_assigned(p_row, p_uid);
$$;

-- Ids (text, form order) of required field items that are empty on the row; null when none.
create function private.erp_form_missing(p_form public.erp_forms, p_row uuid) returns text[]
    language sql stable security definer
    set search_path to ''
    as $$
  select array_agg(t.e ->> 'field_id' order by t.o)
    from jsonb_array_elements(p_form.items) with ordinality t(e, o)
    join public.erp_fields f on f.id = (t.e ->> 'field_id')::uuid and f.table_id = p_form.table_id
    join public.erp_rows r on r.id = p_row
   where t.e ->> 't' = 'field'
     and coalesce((t.e ->> 'required')::boolean, false)
     and f.active
     and f.type not in ('lookup', 'rollup', 'auto_number')
     and coalesce(f.config ->> 'assign', '') <> 'true'
     and case when f.type = 'link' then cardinality(private.erp_link_side(f, p_row)) = 0
              else not (r.cells ? (f.id)::text) end;
$$;

create function public.app_erp_submit_form(p_form uuid, p_form_version integer, p_schema_version integer, p_cells jsonb,
    p_row uuid default null, p_base_version integer default null, p_client_op uuid default null) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_forms; v_t public.erp_tables; v_key text; v_fid uuid; v_fld public.erp_fields;
  v_out jsonb; v_id uuid; v_miss text[]; v_edit boolean;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_forms f where f.id = p_form and f.company_id = v_co for share;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can(v_f.table_id, 'form') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_t from public.erp_tables t where t.id = v_f.table_id;
  if not v_f.active or v_t.retired_at is not null
     or exists (select 1 from public.erp_modules m where m.id = v_t.module_id and m.retired_at is not null) then
    perform private.erp_invalid('retired'); end if;
  if p_form_version is distinct from v_f.version then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"form","conflicts":[]}'; end if;
  if jsonb_typeof(p_cells) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  v_edit := private.erp_can(v_f.table_id, 'edit');
  for v_key in select k.key from jsonb_each(p_cells) k loop
    begin v_fid := v_key::uuid;
    exception when invalid_text_representation then perform private.erp_invalid('bad_value'); end;
    select * into v_fld from public.erp_fields x where x.id = v_fid and x.table_id = v_f.table_id and x.active;
    if not found or v_fld.type in ('lookup', 'rollup', 'auto_number')
       or not exists (select 1 from jsonb_array_elements(v_f.items) e where e ->> 't' = 'field' and e ->> 'field_id' = v_key) then
      perform private.erp_invalid('bad_value', v_fid); end if;
    if not v_edit and coalesce(v_fld.config ->> 'assign', '') = 'true' then
      raise exception 'erp: forbidden' using errcode = '42501', detail = jsonb_build_object('field_id', v_fid)::text; end if;
  end loop;
  perform set_config('erp.form_id', p_form::text, true);
  if v_f.kind = 'create' then
    if p_base_version is not null then perform private.erp_invalid('bad_value'); end if;
    v_out := private.erp_row_create(v_f.table_id, p_row, p_cells, p_client_op);
    v_id := (v_out ->> 'id')::uuid;
  else
    if p_row is null or p_base_version is null then perform private.erp_invalid('bad_value'); end if;
    if not exists (select 1 from public.erp_rows r where r.id = p_row and r.company_id = v_co
                      and r.table_id = v_f.table_id and r.deleted_at is null) then
      raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if not v_edit and not private.erp_row_mine(p_row, auth.uid()) then
      raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_out := private.erp_row_save(p_row, p_base_version, p_schema_version, p_cells, p_client_op);
    v_id := p_row;
  end if;
  v_miss := private.erp_form_missing(v_f, v_id);
  if v_miss is not null then perform private.erp_invalid('required', null, null, v_miss); end if;
  perform set_config('erp.form_id', '', true);
  return v_out;
end; $$;

create function public.app_erp_form_rows(p_form uuid, p_search text default ''::text, p_offset integer default 0, p_limit integer default 20) returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_forms; v_t public.erp_tables; v_key text; v_pk text; v_all boolean;
  v_rows jsonb; v_total int;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_forms f where f.id = p_form and f.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can_build() and not (v_f.active and private.erp_can(v_f.table_id, 'form')) then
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

create function public.app_erp_my_rows(p_table uuid default null::uuid, p_search text default ''::text, p_offset integer default 0, p_limit integer default 50) returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_key text; v_rows jsonb; v_total int;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if char_length(coalesce(p_search, '')) > 200 or p_offset is null or p_offset < 0
     or p_limit is null or p_limit not between 1 and 100 then
    perform private.erp_invalid('bad_value'); end if;
  v_key := private.erp_name_key(coalesce(p_search, ''));
  with m as (
    select r.id, r.table_id, r.cells -> t.primary_field_id::text as p, r.auto_no, r.updated_at,
           (r.created_by = auth.uid()) as created, private.erp_is_assigned(r.id, auth.uid()) as assigned
      from public.erp_rows r
      join public.erp_tables t on t.id = r.table_id and t.retired_at is null
     where r.company_id = v_co and r.deleted_at is null and (p_table is null or r.table_id = p_table)
       and not exists (select 1 from public.erp_modules mo where mo.id = t.module_id and mo.retired_at is not null)
       and private.erp_can(t.id, 'view') and private.erp_row_mine(r.id, auth.uid())
       and (v_key = '' or strpos(private.erp_name_key(coalesce(r.cells ->> t.primary_field_id::text, '')), v_key) > 0
            or strpos(coalesce(r.auto_no::text, ''), v_key) > 0))
  select (select count(*) from m),
         coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'table_id', q.table_id, 'p', q.p, 'auto_no', q.auto_no,
                                    'updated_at', q.updated_at, 'created', q.created, 'assigned', q.assigned)
                                    order by q.updated_at desc, q.id)
                     from (select * from m order by updated_at desc, id offset p_offset limit p_limit) q), '[]'::jsonb)
    into v_total, v_rows;
  return jsonb_build_object('rows', v_rows, 'total', v_total);
end; $$;

revoke all on function private.erp_row_mine(uuid, uuid) from public, anon, authenticated;
revoke all on function private.erp_form_missing(public.erp_forms, uuid) from public, anon, authenticated;
revoke all on function public.app_erp_submit_form(uuid, integer, integer, jsonb, uuid, integer, uuid) from public, anon;
grant execute on function public.app_erp_submit_form(uuid, integer, integer, jsonb, uuid, integer, uuid) to authenticated;
revoke all on function public.app_erp_form_rows(uuid, text, integer, integer) from public, anon;
grant execute on function public.app_erp_form_rows(uuid, text, integer, integer) to authenticated;
revoke all on function public.app_erp_my_rows(uuid, text, integer, integer) from public, anon;
grant execute on function public.app_erp_my_rows(uuid, text, integer, integer) to authenticated;

create or replace function public.app_erp_row_history(p_row uuid, p_before_seq bigint DEFAULT NULL::bigint, p_limit integer DEFAULT 50) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_r public.erp_rows; v_lim int := least(100, greatest(1, coalesce(p_limit, 50)));
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_r from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_r.deleted_at is not null and not private.erp_can_build() then
    raise exception 'erp: not found' using errcode = 'P0002'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('seq', h.seq::text, 'at', h.at,
           'actor_name', coalesce(pr.full_name, ''),
           'op', case h.op when 'create' then 'create' when 'delete' then 'delete' else 'update' end,
           'field_id', h.field_id,
           'old', case when h.op in ('create', 'delete') then null else h.old end,
           'new', case when h.op in ('create', 'delete') then null else h.new end)
         || case when fo.id is not null then jsonb_build_object('form', jsonb_build_object('id', fo.id, 'name_fa', fo.name_fa, 'name_en', fo.name_en, 'active', fo.active)) else '{}'::jsonb end
         || case when lf.type = 'link' and h.op not in ('create', 'delete') then jsonb_build_object('refs',
              (select coalesce(jsonb_object_agg(u.id::text,
                        jsonb_build_object('p', coalesce(rr.cells -> pf.id::text, 'null'::jsonb), 'deleted', rr.deleted_at is not null)
                        || case when pf.type = 'auto_number' then jsonb_build_object('auto_no', rr.auto_no) else '{}'::jsonb end),
                      '{}'::jsonb)
                 from unnest(private.erp_uuids(h.old) || private.erp_uuids(h.new)
                             || private.erp_uuids(h.new -> 'added') || private.erp_uuids(h.new -> 'removed')) as u(id)
                 join public.erp_rows rr on rr.id = u.id and rr.company_id = v_co
                 join public.erp_tables tp on tp.id = (lf.config ->> 'target_table_id')::uuid
                 join public.erp_fields pf on pf.id = tp.primary_field_id))
            else '{}'::jsonb end
         order by h.seq desc)
      from (select c.* from public.erp_changes c
             where c.row_id = p_row and c.company_id = v_co and (p_before_seq is null or c.seq < p_before_seq)
             order by c.seq desc limit v_lim) h
      left join public.profiles pr on pr.id = h.actor
      left join public.erp_forms fo on fo.id = h.form_id and fo.company_id = v_co
      left join public.erp_fields lf on lf.id = h.field_id and lf.company_id = v_co), '[]'::jsonb);
end; $$;
