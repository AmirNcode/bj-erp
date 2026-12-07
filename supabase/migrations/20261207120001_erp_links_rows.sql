-- ERP tables engine (FR-102 b) Task 2: link writes on create / save / delete rows.
-- Spec docs/specs/2026-12-07-erp-links-design.md §4.1, §6.1. Forward-only. Redefines (every current behaviour
-- kept) public.app_erp_create_row, public.app_erp_save_row, public.app_erp_delete_rows.
-- Lock order (plan Global Constraints): erp_tables rows in one uuid order, then every erp_rows row involved in
-- one uuid-ordered statement. deadlock_detected -> erp: conflict {"reason":"busy"}.

-- ================================================================ helpers
-- Lenient uuid list of a JSON array: non-array / non-uuid elements are skipped (only used to collect rows to lock).
create function private.erp_uuids(p_arr jsonb) returns uuid[]
  language sql immutable security definer set search_path to '' as $$
  select coalesce(array_agg(distinct (e #>> '{}')::uuid), '{}'::uuid[])
    from jsonb_array_elements(case when jsonb_typeof(p_arr) = 'array' then p_arr else '[]'::jsonb end) e
   where jsonb_typeof(e) = 'string'
     and (e #>> '{}') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
$$;

-- Strict uuid list: a JSON array of unique uuid strings, else bad_value.
create function private.erp_link_ids(p_arr jsonb, p_field uuid) returns uuid[]
  language plpgsql immutable security definer set search_path to '' as $$
declare v_ids uuid[]; v_n int;
begin
  if jsonb_typeof(p_arr) is distinct from 'array' then perform private.erp_invalid('bad_value', p_field); end if;
  select count(*) into v_n from jsonb_array_elements(p_arr) e
   where jsonb_typeof(e) = 'string'
     and (e #>> '{}') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  if v_n <> jsonb_array_length(p_arr) then perform private.erp_invalid('bad_value', p_field); end if;
  select coalesce(array_agg((e #>> '{}')::uuid order by o), '{}'::uuid[]) into v_ids
    from jsonb_array_elements(p_arr) with ordinality x(e, o);
  if (select count(distinct u) from unnest(v_ids) u) <> coalesce(array_length(v_ids, 1), 0) then
    perform private.erp_invalid('bad_value', p_field); end if;
  return v_ids;
end; $$;

-- Row output of every write; Task 3 redefines it to add `computed`.
create function private.erp_row_out(r public.erp_rows) returns jsonb
  language sql stable security definer set search_path to '' as $$
  select private.erp_row_json(r);
$$;

-- The other ends of p_row's live edges on this field's side, in this side's order.
create function private.erp_link_side(p_field public.erp_fields, p_row uuid) returns uuid[]
  language sql stable security definer set search_path to '' as $$
  select coalesce(case when coalesce((p_field.config->>'owner')::boolean, false)
    then (select array_agg(l.to_row order by l.position, l.created_at, l.to_row)
            from public.erp_links l where l.field_id = p_field.id and l.from_row = p_row and l.deleted_at is null)
    else (select array_agg(l.from_row order by l.created_at, l.from_row)
            from public.erp_links l where l.field_id = (p_field.config->>'reverse_field_id')::uuid
             and l.to_row = p_row and l.deleted_at is null) end, '{}'::uuid[]);
$$;

-- The other-side rows a save of p_val would link or unlink (to lock before the write).
create function private.erp_link_touch(p_field public.erp_fields, p_row uuid, p_val jsonb) returns uuid[]
  language plpgsql stable security definer set search_path to '' as $$
declare v_cur uuid[] := private.erp_link_side(p_field, p_row); v_req uuid[];
begin
  if jsonb_typeof(p_val) = 'object' then
    return array(select distinct x from unnest(private.erp_uuids(p_val->'added') || private.erp_uuids(p_val->'removed')) x);
  end if;
  v_req := case when jsonb_typeof(p_val) = 'array' then private.erp_uuids(p_val) else '{}'::uuid[] end;
  return array(select x from unnest(v_cur) x where x <> all(v_req)
               union select x from unnest(v_req) x where x <> all(v_cur));
end; $$;

-- Applies one link value to one row (called inside create / save after all locks and core checks).
-- Returns null when nothing changed, else {"f": field, "o": old, "n": new} for the saved row's log entry.
create function private.erp_link_set(p_field public.erp_fields, p_row uuid, p_val jsonb, p_client_op uuid) returns jsonb
  language plpgsql security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_is_owner boolean; v_owner uuid; v_opp public.erp_fields; v_target uuid;
  v_cur uuid[]; v_new uuid[]; v_add uuid[]; v_rem uuid[]; v_x uuid; v_xver int; v_xtab uuid;
  v_old jsonb := '{}'::jsonb; v_xo uuid[]; v_xn uuid[]; v_in uuid[]; v_n int;
begin
  if not p_field.active then perform private.erp_invalid('retired', p_field.id); end if;
  v_is_owner := coalesce((p_field.config->>'owner')::boolean, false);
  v_owner := case when v_is_owner then p_field.id else (p_field.config->>'reverse_field_id')::uuid end;
  select * into v_opp from public.erp_fields where id = (p_field.config->>'reverse_field_id')::uuid;
  v_target := (p_field.config->>'target_table_id')::uuid;
  v_cur := private.erp_link_side(p_field, p_row);
  -- parse
  if p_val is null or jsonb_typeof(p_val) = 'null' then v_new := '{}'::uuid[];
  elsif jsonb_typeof(p_val) = 'array' then v_new := private.erp_link_ids(p_val, p_field.id);
  elsif jsonb_typeof(p_val) = 'object' then
    if (select count(*) from jsonb_object_keys(p_val)) <> 2 or not (p_val ? 'added') or not (p_val ? 'removed') then
      perform private.erp_invalid('bad_value', p_field.id); end if;
    v_add := private.erp_link_ids(p_val->'added', p_field.id);
    v_rem := private.erp_link_ids(p_val->'removed', p_field.id);
    if exists (select 1 from unnest(v_add) a where a = any(v_rem)) then
      perform private.erp_invalid('bad_value', p_field.id); end if;
    v_new := array(select x from unnest(v_cur) with ordinality t(x, o) where x <> all(v_rem) order by o)
          || array(select x from unnest(v_add) with ordinality t(x, o) where x <> all(v_cur) order by o);
  else perform private.erp_invalid('bad_value', p_field.id); end if;
  v_add := array(select x from unnest(v_new) with ordinality t(x, o) where x <> all(v_cur) order by o);
  v_rem := array(select x from unnest(v_cur) with ordinality t(x, o) where x <> all(v_new) order by o);
  if v_new = v_cur then return null; end if;
  if v_is_owner is false and cardinality(v_add) = 0 and cardinality(v_rem) = 0 then return null; end if;
  -- targets exist and are live; target table / module not retired
  if cardinality(v_add) > 0 then
    select count(*) into v_n from public.erp_rows r
     where r.id = any(v_add) and r.table_id = v_target and r.company_id = v_co and r.deleted_at is null;
    if v_n <> cardinality(v_add) then perform private.erp_invalid('bad_value', p_field.id); end if;
    if exists (select 1 from public.erp_tables t where t.id = v_target
                 and (t.retired_at is not null
                      or exists (select 1 from public.erp_modules m where m.id = t.module_id and m.retired_at is not null))) then
      perform private.erp_invalid('retired'); end if;
  end if;
  perform 1 from (select id from public.erp_rows where id = any(array[p_row] || v_add || v_rem) order by id for update) l;
  -- single / cap on the final state
  if not coalesce((p_field.config->>'multiple')::boolean, false) and cardinality(v_new) > 1 then
    perform private.erp_invalid('link_single', p_field.id); end if;
  if v_is_owner and cardinality(v_new) > 1000 then perform private.erp_invalid('too_many_links', p_field.id); end if;
  foreach v_x in array v_add loop
    if not v_is_owner then
      if (select count(*) from public.erp_links l where l.field_id = v_owner and l.from_row = v_x and l.deleted_at is null) >= 1000 then
        perform private.erp_invalid('too_many_links', p_field.id); end if;
      if not coalesce((v_opp.config->>'multiple')::boolean, false)
         and exists (select 1 from public.erp_links l where l.field_id = v_owner and l.from_row = v_x and l.deleted_at is null) then
        perform private.erp_invalid('link_single', p_field.id); end if;
    else
      if not coalesce((v_opp.config->>'multiple')::boolean, false)
         and exists (select 1 from public.erp_links l where l.field_id = v_owner and l.to_row = v_x
                       and l.from_row <> p_row and l.deleted_at is null) then
        perform private.erp_invalid('link_single', p_field.id); end if;
    end if;
  end loop;
  -- owner lists of the other rows before the write (when they hold the owner side)
  if not v_is_owner then
    foreach v_x in array (v_add || v_rem) loop
      v_old := v_old || jsonb_build_object(v_x::text, to_jsonb(private.erp_link_side(v_opp, v_x)));
    end loop;
  end if;
  -- write edges
  foreach v_x in array v_rem loop
    update public.erp_links set deleted_at = now(), deleted_by = auth.uid()
     where field_id = v_owner and deleted_at is null
       and ((v_is_owner and from_row = p_row and to_row = v_x) or (not v_is_owner and from_row = v_x and to_row = p_row));
  end loop;
  if v_is_owner then
    update public.erp_links l set position = t.o - 1
      from unnest(v_new) with ordinality t(x, o)
     where l.field_id = v_owner and l.from_row = p_row and l.to_row = t.x and l.deleted_at is null and l.position <> t.o - 1;
    insert into public.erp_links(company_id, field_id, from_row, to_row, position, created_by)
      select v_co, v_owner, p_row, t.x, t.o - 1, auth.uid()
        from unnest(v_new) with ordinality t(x, o) where t.x = any(v_add);
  else
    foreach v_x in array v_add loop
      insert into public.erp_links(company_id, field_id, from_row, to_row, position, created_by)
        values (v_co, v_owner, v_x, p_row, coalesce((select max(l.position) from public.erp_links l
          where l.field_id = v_owner and l.from_row = v_x and l.deleted_at is null), -1) + 1, auth.uid());
    end loop;
  end if;
  -- bump and log the rows on the other side
  foreach v_x in array (v_add || v_rem) loop
    update public.erp_rows set version = version + 1, updated_at = now(), updated_by = auth.uid()
     where id = v_x returning version, table_id into v_xver, v_xtab;
    if not v_is_owner then
      v_xo := array(select jsonb_array_elements_text(v_old -> v_x::text)::uuid);
      v_xn := private.erp_link_side(v_opp, v_x);
      perform private.erp_log('row', v_x, v_xtab, v_x, v_opp.id, 'update', v_xver,
        case when cardinality(v_xo) = 0 then null else to_jsonb(v_xo) end,
        case when cardinality(v_xn) = 0 then null else to_jsonb(v_xn) end, p_client_op);
    else
      perform private.erp_log('row', v_x, v_xtab, v_x, v_opp.id, 'update', v_xver, null,
        jsonb_build_object('added', case when v_x = any(v_add) then jsonb_build_array(p_row) else '[]'::jsonb end,
                           'removed', case when v_x = any(v_rem) then jsonb_build_array(p_row) else '[]'::jsonb end), p_client_op);
    end if;
  end loop;
  if v_is_owner then
    return jsonb_build_object('f', p_field.id, 'o', case when cardinality(v_cur) = 0 then null else to_jsonb(v_cur) end,
      'n', case when cardinality(v_new) = 0 then null else to_jsonb(v_new) end);
  end if;
  return jsonb_build_object('f', p_field.id, 'o', null,
    'n', jsonb_build_object('added', to_jsonb(v_add), 'removed', to_jsonb(v_rem)));
end; $$;

revoke all on function private.erp_uuids(jsonb), private.erp_link_ids(jsonb, uuid), private.erp_row_out(public.erp_rows),
  private.erp_link_side(public.erp_fields, uuid), private.erp_link_touch(public.erp_fields, uuid, jsonb),
  private.erp_link_set(public.erp_fields, uuid, jsonb, uuid) from public, anon, authenticated;

-- ================================================================ app_erp_save_row
create or replace function public.app_erp_save_row(p_row uuid, p_base_version integer, p_schema_version integer,
    p_cells jsonb, p_client_op uuid default null) returns jsonb
  language plpgsql security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_res jsonb; v_table uuid; v_tbl public.erp_tables; v_row public.erp_rows;
  v_key text; v_val jsonb; v_f public.erp_fields; v_fid uuid; v_keys uuid[] := '{}'; v_new jsonb; v_old jsonb;
  v_cells jsonb; v_changed jsonb := '[]'; v_conf jsonb; v_out jsonb; e jsonb;
  v_tabs uuid[] := '{}'; v_ids uuid[]; v_ftype text;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select r.table_id into v_table from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can(v_table, 'edit') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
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
      v_new := private.erp_cell(v_f, v_val);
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

-- ================================================================ app_erp_create_row
create or replace function public.app_erp_create_row(p_table uuid, p_id uuid default null, p_cells jsonb default '{}'::jsonb,
    p_client_op uuid default null) returns jsonb
  language plpgsql security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_res jsonb; v_tbl public.erp_tables; v_id uuid; v_f public.erp_fields;
  v_key text; v_val jsonb; v_new jsonb; v_cells jsonb := '{}'; v_no bigint; v_row public.erp_rows; v_out jsonb;
  v_tabs uuid[] := '{}'; v_tid uuid; v_ids uuid[] := '{}'; v_e jsonb;
begin
  if v_co is null or not private.erp_can(p_table, 'edit') then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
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

-- ================================================================ app_erp_delete_rows
create or replace function public.app_erp_delete_rows(p_ids uuid[], p_client_op uuid default null) returns integer
  language plpgsql security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_ids uuid[]; v_found int; v_tables int; v_table uuid; v_tbl public.erp_tables;
  v_res jsonb; v_live int; v_id uuid; v_ver int; v_others uuid[]; v_others2 uuid[]; v_otabs uuid[]; v_x uuid; v_xtab uuid;
  v_fid uuid; v_f public.erp_fields; v_old uuid[]; v_new uuid[]; v_gone uuid[]; v_rev uuid;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select coalesce(array_agg(distinct x), '{}') into v_ids from unnest(p_ids) as u(x) where x is not null;
  if coalesce(array_length(v_ids, 1), 0) = 0 then return 0; end if;
  if array_length(v_ids, 1) > 500 then perform private.erp_invalid('bad_value'); end if;
  select count(*), count(distinct r.table_id), min(r.table_id::text)::uuid into v_found, v_tables, v_table
    from public.erp_rows r where r.id = any(v_ids) and r.company_id = v_co;
  if v_found < array_length(v_ids, 1) then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_tables <> 1 or not private.erp_can(v_table, 'edit') then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  begin
    -- rows on the other end of live edges, and their tables
    select coalesce(array_agg(distinct o), '{}') into v_others from (
      select l.to_row o from public.erp_links l where l.from_row = any(v_ids) and l.deleted_at is null
      union select l.from_row from public.erp_links l where l.to_row = any(v_ids) and l.deleted_at is null) s
     where o <> all(v_ids);
    select coalesce(array_agg(distinct r.table_id), '{}') into v_otabs from public.erp_rows r where r.id = any(v_others);
    perform private.erp_lock_tables(null, array[v_table] || v_otabs);
    select * into v_tbl from public.erp_tables where id = v_table;
    v_res := private.erp_op_get(p_client_op);
    if v_res is not null then return (v_res #>> '{}')::int; end if;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    perform 1 from (select r.id from public.erp_rows r where r.id = any(v_ids || v_others) order by r.id for update) l;
    -- an edge may have appeared between the read and the lock: lock its row (and table) too
    select coalesce(array_agg(distinct o), '{}') into v_others2 from (
      select l.to_row o from public.erp_links l where l.from_row = any(v_ids) and l.deleted_at is null
      union select l.from_row from public.erp_links l where l.to_row = any(v_ids) and l.deleted_at is null) s
     where o <> all(v_ids);
    if exists (select 1 from unnest(v_others2) x where x <> all(v_others)) then
      perform 1 from public.erp_tables t where t.id in (select r.table_id from public.erp_rows r where r.id = any(v_others2))
        and t.id <> v_table for share;
      perform 1 from (select r.id from public.erp_rows r where r.id = any(v_ids || v_others2) order by r.id for update) l;
    end if;
    v_others := v_others2;
    select count(*) into v_live from public.erp_rows r where r.id = any(v_ids) and r.deleted_at is null;
    if v_live < array_length(v_ids, 1) then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    -- clear the edges: one bump and one log per other row and link field that lost edges
    for v_x in select x from unnest(v_others) as u(x) order by x loop
      update public.erp_rows set version = version + 1, updated_at = now(), updated_by = auth.uid()
        where id = v_x returning version, table_id into v_ver, v_xtab;
      -- X holds the owner side
      for v_fid in select distinct l.field_id from public.erp_links l
                    where l.from_row = v_x and l.to_row = any(v_ids) and l.deleted_at is null order by 1 loop
        select * into v_f from public.erp_fields where id = v_fid;
        v_old := private.erp_link_side(v_f, v_x);
        update public.erp_links set deleted_at = now(), deleted_by = auth.uid()
          where field_id = v_fid and from_row = v_x and to_row = any(v_ids) and deleted_at is null;
        v_new := private.erp_link_side(v_f, v_x);
        perform private.erp_log('row', v_x, v_xtab, v_x, v_fid, 'update', v_ver,
          case when cardinality(v_old) = 0 then null else to_jsonb(v_old) end,
          case when cardinality(v_new) = 0 then null else to_jsonb(v_new) end, p_client_op);
      end loop;
      -- X holds the reverse side
      for v_fid in select distinct l.field_id from public.erp_links l
                    where l.to_row = v_x and l.from_row = any(v_ids) and l.deleted_at is null order by 1 loop
        select (f.config->>'reverse_field_id')::uuid into v_rev from public.erp_fields f where f.id = v_fid;
        select array_agg(l.from_row order by l.from_row) into v_gone from public.erp_links l
          where l.field_id = v_fid and l.to_row = v_x and l.from_row = any(v_ids) and l.deleted_at is null;
        update public.erp_links set deleted_at = now(), deleted_by = auth.uid()
          where field_id = v_fid and to_row = v_x and from_row = any(v_ids) and deleted_at is null;
        perform private.erp_log('row', v_x, v_xtab, v_x, v_rev, 'update', v_ver, null,
          jsonb_build_object('added', '[]'::jsonb, 'removed', to_jsonb(v_gone)), p_client_op);
      end loop;
    end loop;
    -- edges between rows that are all deleted here
    update public.erp_links set deleted_at = now(), deleted_by = auth.uid()
      where deleted_at is null and (from_row = any(v_ids) or to_row = any(v_ids));
    for v_id in select x from unnest(v_ids) as u(x) order by x loop
      update public.erp_rows set deleted_at = now(), deleted_by = auth.uid(), version = version + 1,
        updated_at = now(), updated_by = auth.uid() where id = v_id returning version into v_ver;
      perform private.erp_log('row', v_id, v_table, v_id, null, 'delete', v_ver, null, null, p_client_op);
    end loop;
    perform private.erp_op_put(p_client_op, 'delete_rows', to_jsonb(array_length(v_ids, 1)));
    return array_length(v_ids, 1);
  exception when deadlock_detected then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
  end;
end; $$;
