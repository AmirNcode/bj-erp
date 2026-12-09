-- ERP tables engine (FR-102 g2) Task 1: sub-forms inside a link field.
-- new_form on form items, app_erp_form ships `subforms`, link_single refusal names both rows.

-- ---------------------------------------------------------------- erp_row_title
create or replace function private.erp_row_title(p_row uuid) returns text
language sql stable security definer set search_path to '' as $$
  select coalesce((
    select coalesce(
      nullif(btrim(case when jsonb_typeof(r.cells -> t.primary_field_id::text) in ('string', 'number')
                        then r.cells -> t.primary_field_id::text #>> '{}' end), ''),
      case when r.auto_no is not null then '#' || r.auto_no::text end)
      from public.erp_rows r join public.erp_tables t on t.id = r.table_id
     where r.id = p_row), '—');
$$;
revoke all on function private.erp_row_title(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- erp_form_items (new_form kept)
create or replace function private.erp_form_items(p_table uuid, p_items jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $fn$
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
         and (v_f.type in ('lookup', 'rollup', 'auto_number', 'formula') or coalesce(v_f.config ->> 'assign', 'false') = 'true') then
        perform private.erp_invalid('bad_item', v_fid); end if;
      v_n := v_n || jsonb_build_object('required', coalesce((it ->> 'required')::boolean, false));
      if it ? 'new_form' and jsonb_typeof(it -> 'new_form') <> 'null' then
        if jsonb_typeof(it -> 'new_form') <> 'string' or lower(it ->> 'new_form') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           or v_f.type <> 'link' then
          perform private.erp_invalid('bad_item', v_fid); end if;
        if not exists (select 1 from public.erp_forms o
                        where o.id = (it ->> 'new_form')::uuid and o.company_id = private.erp_company()
                          and o.kind = 'create' and o.table_id = (v_f.config ->> 'target_table_id')::uuid) then
          perform private.erp_invalid('bad_item', v_fid); end if;
        v_n := v_n || jsonb_build_object('new_form', (it ->> 'new_form')::uuid);
      end if;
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
end; $fn$;

-- ---------------------------------------------------------------- erp_form_read (today's app_erp_form body)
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
revoke all on function private.erp_form_read(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- erp_link_set (named link_single refusal)
create or replace function private.erp_link_set(p_field public.erp_fields, p_row uuid, p_val jsonb, p_client_op uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_is_owner boolean; v_owner uuid; v_opp public.erp_fields; v_target uuid;
  v_cur uuid[]; v_new uuid[]; v_add uuid[]; v_rem uuid[]; v_x uuid; v_xver int; v_xtab uuid;
  v_old jsonb := '{}'::jsonb; v_xo uuid[]; v_xn uuid[]; v_in uuid[]; v_n int; v_h uuid;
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
      if not coalesce((v_opp.config->>'multiple')::boolean, false) then
        v_h := null;
        select l.to_row into v_h from public.erp_links l
         where l.field_id = v_owner and l.from_row = v_x and l.deleted_at is null order by l.created_at limit 1;
        if v_h is not null then
          raise exception 'erp: invalid input' using errcode = '22023', detail = jsonb_strip_nulls(jsonb_build_object(
            'reason', 'link_single', 'field_id', p_field.id, 'clash_field_id', v_opp.id,
            'clash_name_fa', v_opp.name_fa, 'clash_name_en', v_opp.name_en,
            'names', jsonb_build_array(private.erp_row_title(v_x), private.erp_row_title(v_h))))::text;
        end if;
      end if;
    else
      if not coalesce((v_opp.config->>'multiple')::boolean, false) then
        v_h := null;
        select l.from_row into v_h from public.erp_links l
         where l.field_id = v_owner and l.to_row = v_x and l.from_row <> p_row and l.deleted_at is null
         order by l.created_at limit 1;
        if v_h is not null then
          raise exception 'erp: invalid input' using errcode = '22023', detail = jsonb_strip_nulls(jsonb_build_object(
            'reason', 'link_single', 'field_id', p_field.id, 'clash_field_id', v_opp.id,
            'clash_name_fa', v_opp.name_fa, 'clash_name_en', v_opp.name_en,
            'names', jsonb_build_array(private.erp_row_title(v_x), private.erp_row_title(v_h))))::text;
        end if;
      end if;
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

-- ---------------------------------------------------------------- app_erp_form (+ subforms)
-- Never calls itself: a child form may point back at the parent (recursion). Children come from
-- private.erp_form_read and carry no `subforms` of their own (A4: their new_form keys are dropped).
create or replace function public.app_erp_form(p_form uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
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
                  and private.erp_can(cf.table_id, 'form')) then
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
