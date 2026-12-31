-- ERP forms: "show only when" (FR-107 part B). Spec: docs/specs/2026-12-31-erp-rates-form-rules-view-names-design.md §5.
--
-- A field item may hold `show_when`: {"field_id": <checkbox>, "values": true} or {"field_id": <single choice>, "values": [option ids]}.
-- The page asks before hiding something that holds a value and sends the clearing as a null. The database never
-- clears on its own: it refuses a submit that would leave a hidden field with a value the person did not decide about.
-- `lib/erp/forms.ts` (shownItems) is the same rule in TypeScript; both run tests/fixtures/erp-form-visibility-cases.json.

-- Fields a rule may hide: a form can clear them, and they are not tied to a second field.
create function private.erp_form_can_hide(p_type text, p_config jsonb) returns boolean
  language sql immutable set search_path to '' as $$
  select p_type not in ('link', 'names', 'province', 'city', 'lookup', 'rollup', 'formula', 'auto_number',
           'created_at', 'created_by', 'updated_at', 'updated_by')
     and coalesce(p_config ->> 'assign', '') <> 'true';
$$;

create function private.erp_form_has_rules(p_items jsonb) returns boolean
  language sql immutable set search_path to '' as $$
  select exists (select 1 from jsonb_array_elements(p_items) i where i ? 'show_when');
$$;

create function private.erp_form_defs(p_table uuid) returns jsonb
  language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'type', f.type, 'active', f.active, 'config', f.config)), '[]'::jsonb)
    from public.erp_fields f where f.table_id = p_table;
$$;

-- The rules that work. A broken one (controller retired, retyped, off the form or ruled itself; no chosen option
-- left; the field became one that may not be hidden) is left out, so its field is always shown.
create function private.erp_form_rules(p_items jsonb, p_fields jsonb)
  returns table(field_id text, controller text, vals jsonb)
  language sql immutable set search_path to '' as $$
  select i ->> 'field_id', c ->> 'id', i -> 'show_when' -> 'values'
    from jsonb_array_elements(p_items) i
    join jsonb_array_elements(p_fields) f on f ->> 'id' = i ->> 'field_id'
    join jsonb_array_elements(p_fields) c on c ->> 'id' = i -> 'show_when' ->> 'field_id'
   where i ->> 't' = 'field' and i ? 'show_when'
     and (f ->> 'active')::boolean and private.erp_form_can_hide(f ->> 'type', f -> 'config')
     and (c ->> 'active')::boolean and c ->> 'id' <> f ->> 'id'
     and exists (select 1 from jsonb_array_elements(p_items) ci
                  where ci ->> 't' = 'field' and ci ->> 'field_id' = c ->> 'id' and not ci ? 'show_when')
     and case c ->> 'type'
           when 'checkbox' then i -> 'show_when' -> 'values' = 'true'::jsonb
           when 'single_select' then jsonb_typeof(i -> 'show_when' -> 'values') = 'array' and exists (
             select 1 from jsonb_array_elements(coalesce(c -> 'config' -> 'options', '[]'::jsonb)) o
              where (o ->> 'active')::boolean and (i -> 'show_when' -> 'values') @> jsonb_build_array(o -> 'id'))
           else false end;
$$;

-- The active item fields a person sees with these values, in form order.
create function private.erp_form_shown(p_items jsonb, p_fields jsonb, p_cells jsonb) returns text[]
  language sql immutable set search_path to '' as $$
  select coalesce(array_agg(i ->> 'field_id' order by o), '{}')
    from jsonb_array_elements(p_items) with ordinality t(i, o)
    join jsonb_array_elements(p_fields) f on f ->> 'id' = i ->> 'field_id'
   where i ->> 't' = 'field' and (f ->> 'active')::boolean
     and not exists (select 1 from private.erp_form_rules(p_items, p_fields) r
                      where r.field_id = i ->> 'field_id'
                        and case when r.vals = 'true'::jsonb then p_cells -> r.controller is distinct from 'true'::jsonb
                                 else not coalesce(r.vals @> jsonb_build_array(p_cells -> r.controller), false) end);
$$;

-- Refuses a submit that would hide or change something the person did not decide (§5.3). The caller holds the
-- table locks, has checked who may touch the row, and passes p_row null for a new row.
create function private.erp_form_check_shown(p_form public.erp_forms, p_row uuid, p_base_version int, p_schema_version int, p_cells jsonb)
  returns void language plpgsql stable security definer set search_path to '' as $$
declare
  v_defs jsonb := private.erp_form_defs(p_form.table_id); v_before jsonb := '{}'; v_after jsonb; v_was text[]; v_now text[];
  v_ctl text[]; v_fid text; v_empty constant jsonb := '[null, false, "", []]';
begin
  if not private.erp_form_has_rules(p_form.items) then return; end if;
  if p_row is not null then
    -- A ruled field that became, or stopped being, an assignment after the page loaded: a clearing agreed to for an
    -- ordinary person field must not remove an assignment. Editors may write those, so nothing else would stop it.
    if exists (select 1 from jsonb_array_elements(p_form.items) i
                 join public.erp_changes c on c.entity = 'field' and c.table_id = p_form.table_id and c.field_id::text = i ->> 'field_id'
                where i ? 'show_when' and p_cells ? (i ->> 'field_id') and c.row_version > p_schema_version
                  and c.old -> 'config' -> 'assign' is distinct from c.new -> 'config' -> 'assign') then
      raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"schema","conflicts":[]}'; end if;
    -- controllers that someone changed after the page loaded
    select array_agg(distinct r.controller) into v_ctl from private.erp_form_rules(p_form.items, v_defs) r
     where exists (select 1 from public.erp_changes c where c.entity = 'row' and c.row_id = p_row
                      and c.field_id::text = r.controller and c.row_version > p_base_version);
    if exists (select 1 from unnest(v_ctl) as c(id) where p_cells ? c.id) then return; end if;  -- erp_row_save: a cell conflict
    if v_ctl is not null then
      raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"visibility","conflicts":[]}'; end if;
    select r.cells into v_before from public.erp_rows r where r.id = p_row;
    v_was := private.erp_form_shown(p_form.items, v_defs, v_before);
  else
    -- what erp_row_create fills in when the key is absent
    select coalesce(jsonb_object_agg(f.id, f.config -> 'default'), '{}') into v_before from public.erp_fields f
     where f.table_id = p_form.table_id and f.active and f.type in ('single_select', 'multi_select', 'checkbox')
       and not v_empty @> jsonb_build_array(f.config -> 'default')
       and (f.type = 'checkbox' or exists (select 1 from jsonb_array_elements(coalesce(f.config -> 'options', '[]'::jsonb)) o
             where (o ->> 'active')::boolean and (f.config -> 'default' = o -> 'id'
                or (jsonb_typeof(f.config -> 'default') = 'array' and f.config -> 'default' @> jsonb_build_array(o -> 'id')))));
  end if;
  v_after := jsonb_strip_nulls(v_before || p_cells);
  v_now := private.erp_form_shown(p_form.items, v_defs, v_after);
  -- hidden by this submit (or from the start, on a new row) and left holding a value
  if exists (select 1 from private.erp_form_rules(p_form.items, v_defs) r
              where r.field_id <> all(v_now) and (v_was is null or r.field_id = any(v_was))
                and v_before ? r.field_id and not p_cells ? r.field_id) then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"visibility","conflicts":[]}'; end if;
  -- hidden before and after, yet sent; or hidden and sent with a value
  select r.field_id into v_fid from private.erp_form_rules(p_form.items, v_defs) r
   where r.field_id <> all(v_now) and p_cells ? r.field_id
     and (r.field_id <> all(v_was) or not v_empty @> jsonb_build_array(p_cells -> r.field_id)) limit 1;
  if found then perform private.erp_invalid('bad_value', v_fid::uuid); end if;
end $$;

-- ── current functions, with the FR-107 parts ─────────────────────────────────

CREATE OR REPLACE FUNCTION private.erp_form_items(p_table uuid, p_items jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  it jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb; v_fid uuid; v_f public.erp_fields; v_seen uuid[] := '{}';
  v_hseen text[] := '{}'; v_k text; v_s text; v_t text; v_id text; v_w jsonb; v_c public.erp_fields;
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
         and (v_f.type in ('lookup', 'rollup', 'auto_number', 'formula', 'created_at', 'created_by', 'updated_at', 'updated_by') or coalesce(v_f.config ->> 'assign', 'false') = 'true') then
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
      -- "show only when" (FR-107): shape and options here; the controller's own item after the loop
      if it ? 'show_when' and jsonb_typeof(it -> 'show_when') <> 'null' then
        v_w := it -> 'show_when';
        if jsonb_typeof(v_w) <> 'object' or jsonb_typeof(v_w -> 'field_id') is distinct from 'string'
           or not private.erp_form_can_hide(v_f.type, v_f.config) then perform private.erp_invalid('bad_item', v_fid); end if;
        select * into v_c from public.erp_fields f where f.id::text = lower(v_w ->> 'field_id') and f.table_id = p_table;
        if not found or not v_c.active or v_c.id = v_fid then perform private.erp_invalid('bad_item', v_fid); end if;
        if v_c.type = 'checkbox' then
          if v_w -> 'values' is distinct from 'true'::jsonb then perform private.erp_invalid('bad_item', v_fid); end if;
        elsif v_c.type = 'single_select' then
          if jsonb_typeof(v_w -> 'values') is distinct from 'array' or jsonb_array_length(v_w -> 'values') not between 1 and 50
             or exists (select 1 from jsonb_array_elements(v_w -> 'values') o
                         where jsonb_typeof(o) <> 'string' or not exists (
                           select 1 from jsonb_array_elements(coalesce(v_c.config -> 'options', '[]'::jsonb)) c where c -> 'id' = o)) then
            perform private.erp_invalid('bad_item', v_fid); end if;
        else perform private.erp_invalid('bad_item', v_fid); end if;
        v_n := v_n || jsonb_build_object('show_when', jsonb_build_object('field_id', v_c.id, 'values', v_w -> 'values'));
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
  -- the controller is on this form and is always shown itself
  select (i ->> 'field_id')::uuid into v_fid from jsonb_array_elements(v_out) i
   where i ? 'show_when' and not exists (select 1 from jsonb_array_elements(v_out) c
           where c ->> 'field_id' = i -> 'show_when' ->> 'field_id' and not c ? 'show_when') limit 1;
  if found then perform private.erp_invalid('bad_item', v_fid); end if;
  return v_out;
end; $_$;

CREATE OR REPLACE FUNCTION private.erp_form_missing(p_form public.erp_forms, p_row uuid) RETURNS text[]
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select array_agg(t.e ->> 'field_id' order by t.o)
    from jsonb_array_elements(p_form.items) with ordinality t(e, o)
    join public.erp_fields f on f.id = (t.e ->> 'field_id')::uuid and f.table_id = p_form.table_id
    join public.erp_rows r on r.id = p_row
   where t.e ->> 't' = 'field'
     and coalesce((t.e ->> 'required')::boolean, false)
     and f.active
     and f.id::text = any(private.erp_form_shown(p_form.items, private.erp_form_defs(p_form.table_id), r.cells))
     and f.type not in ('lookup', 'rollup', 'auto_number', 'formula', 'created_at', 'created_by', 'updated_at', 'updated_by')
     and coalesce(f.config ->> 'assign', '') <> 'true'
     and case when f.type = 'link' then cardinality(private.erp_link_side(f, p_row)) = 0
              else not (r.cells ? (f.id)::text) end;
$$;

CREATE OR REPLACE FUNCTION public.app_erp_save_form(p jsonb) RETURNS jsonb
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
      -- FR-107: a builder that loaded another version, or one too old to know "show only when", would drop rules
      if (case when p ? 'base_version' then (p ->> 'base_version')::int is distinct from v_old.version
               else p ? 'items' and private.erp_form_has_rules(v_old.items) end) then
        raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"form","conflicts":[]}'; end if;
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

CREATE OR REPLACE FUNCTION public.app_erp_submit_form(p_form uuid, p_form_version integer, p_schema_version integer, p_cells jsonb, p_row uuid DEFAULT NULL::uuid, p_base_version integer DEFAULT NULL::integer, p_client_op uuid DEFAULT NULL::uuid, p_new jsonb DEFAULT NULL::jsonb, p_confirm text DEFAULT NULL::text) RETURNS jsonb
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
  v_saves jsonb; v_ctx jsonb; v_created jsonb; v_generated boolean := p_row is null;
  v_cnt int; v_ckey text; v_cpart text; v_rows jsonb := '[]'::jsonb; v_r public.erp_rows; v_ruled boolean;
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
  v_ruled := private.erp_form_has_rules(v_f.items);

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
      -- a used id is refused by erp_row_create, after the replay lookup: a retry must get its first result
      v_ruled := v_ruled or private.erp_form_has_rules(v_cf.items);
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

  -- 5. locks: parent + new rows' tables for no key update, link targets for share, one uuid order.
  -- A form with "show only when" (FR-107) always takes them: its checks below need a row and fields that hold still.
  if v_n > 0 or v_ruled then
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
  end if;
  if v_f.kind = 'create' then p_row := coalesce(p_row, gen_random_uuid());
  elsif p_row is null then perform private.erp_invalid('bad_value'); end if;
  v_saves := jsonb_build_array(jsonb_build_object('row',p_row,'table_id',v_f.table_id,
    'new',v_f.kind = 'create','cells',v_cells));
  for v_i in 1..v_n loop
    v_saves := v_saves || jsonb_build_object('row',v_nid[v_i],'table_id',v_ntab[v_i],
      'new',true,'cells',v_ncells[v_i]);
  end loop;
  v_ctx := private.erp_auto_begin(v_saves, v_upd, v_shr);
  if v_ctx is null and (v_n > 0 or v_ruled) then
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

  -- 5b. "show only when": everything again on what the locks now hold still. It only refuses, it never clears.
  if v_ruled then
    if v_f.kind = 'update' then
      -- who may touch the row comes first, so a refusal says nothing about a record the caller may not see
      if not exists (select 1 from public.erp_rows r where r.id = p_row and r.company_id = v_co
                        and r.table_id = v_f.table_id and r.deleted_at is null) then
        raise exception 'erp: not found' using errcode = 'P0002'; end if;
      if not v_edit and not private.erp_row_mine(p_row, auth.uid()) then
        raise exception 'erp: forbidden' using errcode = '42501'; end if;
    end if;
    if private.erp_form_cells(v_f, p_cells, v_edit) is distinct from v_cells then
      raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"schema","conflicts":[]}'; end if;
    perform private.erp_form_check_shown(v_f, case when v_f.kind = 'update' then p_row end, p_base_version, p_schema_version, v_cells);
    for v_i in 1..v_n loop
      begin
        if exists (select 1 from public.erp_rows r where r.id = v_nid[v_i]) then perform private.erp_invalid('bad_value'); end if;
        select * into v_cf from public.erp_forms g where g.id = v_nform[v_i];
        if private.erp_form_cells(v_cf, v_new -> (v_i - 1) -> 'cells', private.erp_can(v_cf.table_id, 'edit')) is distinct from v_ncells[v_i] then
          raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"schema","conflicts":[]}'; end if;
        perform private.erp_form_check_shown(v_cf, null, null, null, v_ncells[v_i]);
      exception when others then
        get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text, v_det = pg_exception_detail;
        raise exception using errcode = v_state, message = v_msg,
          detail = private.erp_detail_add(v_det, jsonb_build_object('new_row', v_nid[v_i]));
      end;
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

  -- One decision covers the parent and all new rows. Re-read after fills and reverse links.
  if v_ctx is not null then
    if v_generated then v_ctx := v_ctx || jsonb_build_object('generated',v_id); end if;
    v_created := private.erp_automate(v_ctx, array[v_id] || v_nid, p_confirm);
    select private.erp_row_out(r) into v_out from public.erp_rows r where r.id = v_id;
    v_out := v_out || v_created;
  end if;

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

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('erp_form_can_hide', 'erp_form_has_rules', 'erp_form_rules', 'erp_form_shown',
              'erp_form_defs', 'erp_form_check_shown') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $$;
