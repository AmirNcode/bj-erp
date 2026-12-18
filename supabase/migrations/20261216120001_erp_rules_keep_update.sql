-- FR-105 addition (spec §13, owner test of 2026-12-16), part 2:
--   "Keep up to date" on copied fields (D16), the "update linked rows" action (D17), no empty rules (D21c).
-- Function bodies are those of schema.sql with the marked changes.

alter table public.erp_automations drop constraint erp_automations_kind_check;
alter table public.erp_automations add constraint erp_automations_kind_check check (kind = any (array['create', 'fill', 'update']));

-- ================================================================ helpers
-- Fields that must change together (A26): an amount goes with its currency field, a city with its province.
create function private.erp_auto_group(f public.erp_fields) returns text
language sql immutable set search_path to '' as $$
  select coalesce(case f.type when 'money' then f.config->>'currency_field_id' when 'city' then f.config->>'province_field_id' end, f.id::text);
$$;

-- The groups of a row that someone changed by hand (A25). The builder's one / several people switch rewrites a cell
-- with the same people, changing a field's type rewrites its cells, and deleting a linked row takes it out of the
-- link; none of these is a change to this row.
create function private.erp_auto_hand(p_row uuid) returns text[]
language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(distinct private.erp_auto_group(f)), '{}'::text[])
    from public.erp_changes c join public.erp_fields f on f.id = c.field_id
   where c.entity = 'row' and c.row_id = p_row and c.automation_id is null
     and not (f.type = 'person' and c.old is not null and c.new is not null
              and (case when jsonb_typeof(c.old) = 'array' then c.old else jsonb_build_array(c.old) end)
                = (case when jsonb_typeof(c.new) = 'array' then c.new else jsonb_build_array(c.new) end))
     and not exists (select from public.erp_changes d where d.table_id = c.table_id and d.entity = 'field'
                       and d.field_id = c.field_id and d.op = 'type' and d.at = c.at)
     and not (f.type = 'link' and exists (
       select from public.erp_changes d where d.entity = 'row' and d.op = 'delete' and d.at = c.at
          and d.row_id = any(private.erp_uuids(c.old) || private.erp_uuids(case when jsonb_typeof(c.new) = 'object' then c.new->'removed' end))));
$$;

-- The part of p_cells that would really change the row.
create function private.erp_auto_diff(p_row public.erp_rows, p_cells jsonb) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare f public.erp_fields; v_key text; v_val jsonb; v_new jsonb; v_old jsonb; v_out jsonb := '{}'; v_cur uuid[]; v_want uuid[];
begin
  for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
    select * into strict f from public.erp_fields where id = v_key::uuid;
    if f.type = 'link' then
      v_cur := private.erp_link_side(f, p_row.id);
      if jsonb_typeof(v_val) = 'object' then
        v_want := array(select u from unnest(v_cur || private.erp_uuids(v_val->'added')) u
                         where u <> all(private.erp_uuids(v_val->'removed')));
      else v_want := coalesce(private.erp_uuids(v_val), '{}'::uuid[]);
      end if;
      if v_cur <@ v_want and v_want <@ v_cur then continue; end if;
    else
      v_old := p_row.cells->v_key;
      v_new := private.erp_cell(f, v_val, v_old);
      if v_new is not distinct from v_old then continue; end if;
      if f.type = 'phone' and v_new is not null and jsonb_typeof(v_old) = 'string'
         and v_new = to_jsonb(private.erp_phone_format(v_old #>> '{}')) then continue; end if;
    end if;
    v_out := v_out || jsonb_build_object(v_key, v_val);
  end loop;
  return v_out;
end; $$;

-- ================================================================ shape, check, save
CREATE OR REPLACE FUNCTION private.erp_automation_shape(p_kind text, p_trigger jsonb, p_action jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_vals jsonb; v_fills jsonb := '[]'::jsonb; v_act jsonb; fl jsonb; s jsonb; v_from jsonb; v_t text; v_n int := 0;
begin
  if jsonb_typeof(p_trigger) is distinct from 'object' or jsonb_typeof(p_action) is distinct from 'object' then
    perform private.erp_invalid('bad_value'); end if;
  v_vals := p_trigger -> 'values';
  if jsonb_typeof(v_vals) is distinct from 'boolean' then
    if jsonb_typeof(v_vals) is distinct from 'array' or jsonb_array_length(v_vals) > 500
       or exists (select 1 from jsonb_array_elements(v_vals) x where jsonb_typeof(x) <> 'string') then
      perform private.erp_invalid('bad_value'); end if;
    select coalesce(jsonb_agg(g.x order by g.o), '[]'::jsonb) into v_vals
      from (select t.x, min(t.o) as o from jsonb_array_elements_text(v_vals) with ordinality t(x, o) group by t.x) g;
  end if;
  v_act := '{}'::jsonb;
  if p_kind in ('create', 'update') then
    if private.erp_auto_uuid(p_action -> 'target_table_id') is not null then
      v_act := v_act || jsonb_build_object('target_table_id', private.erp_auto_uuid(p_action -> 'target_table_id')); end if;
    if private.erp_auto_uuid(p_action -> 'link_field_id') is not null then
      v_act := v_act || jsonb_build_object('link_field_id', private.erp_auto_uuid(p_action -> 'link_field_id')); end if;
    if p_kind = 'create' and private.erp_auto_uuid(p_action -> 'names_field_id') is not null then
      v_act := v_act || jsonb_build_object('names_field_id', private.erp_auto_uuid(p_action -> 'names_field_id')); end if;
  end if;
  if p_action ? 'fills' and jsonb_typeof(p_action -> 'fills') <> 'null' then
    if jsonb_typeof(p_action -> 'fills') <> 'array' or jsonb_array_length(p_action -> 'fills') > 50 then
      perform private.erp_invalid('bad_value'); end if;
    for fl in select x from jsonb_array_elements(p_action -> 'fills') x loop
      if jsonb_typeof(fl) <> 'object' or jsonb_typeof(fl -> 'from') is distinct from 'array'
         or jsonb_array_length(fl -> 'from') > 50 then perform private.erp_invalid('bad_value'); end if;
      if fl ? 'keep' and jsonb_typeof(fl -> 'keep') not in ('boolean', 'null') then perform private.erp_invalid('bad_value'); end if;
      v_from := '[]'::jsonb;
      for s in select x from jsonb_array_elements(fl -> 'from') x loop
        if jsonb_typeof(s) <> 'object' then perform private.erp_invalid('bad_value'); end if;
        v_t := s ->> 't';
        if v_t = 'field' then
          v_from := v_from || jsonb_build_array(jsonb_build_object('t', 'field', 'field_id', private.erp_auto_uuid(s -> 'field_id')));
        elsif v_t = 'fixed' then
          if not s ? 'value' then perform private.erp_invalid('bad_value'); end if;
          v_from := v_from || jsonb_build_array(jsonb_build_object('t', 'fixed', 'value', s -> 'value'));
        elsif v_t in ('actor', 'today', 'name') then
          v_from := v_from || jsonb_build_array(jsonb_build_object('t', v_t));
        else
          perform private.erp_invalid('bad_value');
        end if;
      end loop;
      v_fills := v_fills || jsonb_build_array(jsonb_build_object('field_id', private.erp_auto_uuid(fl -> 'field_id'), 'from', v_from)
        || case when fl -> 'keep' = 'true'::jsonb then '{"keep":true}'::jsonb else '{}'::jsonb end);
    end loop;
  end if;
  v_act := v_act || jsonb_build_object('fills', v_fills);
  return jsonb_build_object('trigger', jsonb_build_object('field_id', private.erp_auto_uuid(p_trigger -> 'field_id'), 'values', v_vals),
                            'action', v_act);
end; $$;

CREATE OR REPLACE FUNCTION private.erp_automation_problem(p_id uuid, p_chain boolean DEFAULT true) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  a public.erp_automations; tf public.erp_fields; lf public.erp_fields; bk public.erp_fields; nf public.erp_fields;
  tgt public.erp_fields; sf public.erp_fields; cf public.erp_fields; v_tab public.erp_tables; v_vals jsonb; v_tt uuid; v_wt uuid;
  fl jsonb; s jsonb; v_seen uuid[] := '{}'; v_fid uuid; v_val jsonb; v_cell jsonb; v_names text[];
  v_cur text; v_scur text; v_has_names boolean; v_back public.erp_fields;
begin
  select * into a from public.erp_automations where id = p_id;
  if not found then return private.erp_auto_p('bad_value'); end if;
  v_fid := nullif(a.trigger ->> 'field_id', '')::uuid;

  -- ---- trigger
  select * into tf from public.erp_fields f where f.id = v_fid and f.company_id = a.company_id;
  if not found or not tf.active or tf.table_id <> a.table_id or tf.type not in ('single_select', 'checkbox') then
    return private.erp_auto_p('rule_trigger', v_fid); end if;
  v_vals := a.trigger -> 'values';
  if tf.type = 'checkbox' then
    if jsonb_typeof(v_vals) is distinct from 'boolean' then return private.erp_auto_p('rule_trigger', tf.id); end if;
  else
    if jsonb_typeof(v_vals) is distinct from 'array' or jsonb_array_length(v_vals) = 0
       or exists (select 1 from jsonb_array_elements(v_vals) x
                   where jsonb_typeof(x) <> 'string'
                      or not exists (select 1 from jsonb_array_elements(coalesce(tf.config -> 'options', '[]'::jsonb)) o
                                      where o ->> 'id' = x #>> '{}' and coalesce((o ->> 'active')::boolean, false))) then
      return private.erp_auto_p('rule_trigger', tf.id); end if;
  end if;

  -- ---- target table and link (create rules)
  v_wt := a.table_id;
  v_has_names := coalesce(a.action ->> 'names_field_id', '') <> '';
  if a.kind in ('create', 'update') then
    v_tt := nullif(a.action ->> 'target_table_id', '')::uuid;
    select t.* into v_tab from public.erp_tables t join public.erp_modules m on m.id = t.module_id
     where t.id = v_tt and t.company_id = a.company_id and t.retired_at is null and m.retired_at is null;
    if not found then return private.erp_auto_p('rule_link'); end if;
    v_wt := v_tt;
    select * into lf from public.erp_fields f where f.id = nullif(a.action ->> 'link_field_id', '')::uuid and f.company_id = a.company_id;
    if not found or not lf.active or lf.type <> 'link' or lf.table_id <> v_tt
       or lf.config ->> 'target_table_id' is distinct from a.table_id::text then
      return private.erp_auto_p('rule_link', nullif(a.action ->> 'link_field_id', '')::uuid); end if;
    select * into bk from public.erp_fields f where f.id = (lf.config ->> 'reverse_field_id')::uuid;
    if not found or not bk.active or bk.table_id <> a.table_id then return private.erp_auto_p('rule_link', lf.id); end if;
    if v_has_names then
      select * into nf from public.erp_fields f where f.id = (a.action ->> 'names_field_id')::uuid and f.company_id = a.company_id;
      if not found or not nf.active or nf.type <> 'names' or nf.table_id <> a.table_id then
        return private.erp_auto_p('rule_trigger', (a.action ->> 'names_field_id')::uuid); end if;
      if not coalesce((bk.config ->> 'multiple')::boolean, false) then return private.erp_auto_p('rule_link_single', bk.id); end if;
    end if;
  elsif v_has_names then
    return private.erp_auto_p('rule_trigger', (a.action ->> 'names_field_id')::uuid);
  end if;

  if a.kind <> 'create' and coalesce(jsonb_array_length(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' end), 0) = 0 then
    return private.erp_auto_p('rule_empty'); end if;

  -- ---- fills
  for fl in select x from jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) x loop
    v_fid := nullif(fl ->> 'field_id', '')::uuid;
    if a.kind <> 'fill' and v_fid = lf.id then return private.erp_auto_p('rule_link', lf.id); end if;
    select * into tgt from public.erp_fields f where f.id = v_fid and f.table_id = v_wt and f.company_id = a.company_id;
    if not found or not private.erp_auto_writable(tgt) or tgt.id = any (v_seen)
       or jsonb_typeof(fl -> 'from') is distinct from 'array' or jsonb_array_length(fl -> 'from') = 0
       or (jsonb_array_length(fl -> 'from') > 1 and not (tgt.type = 'person' and coalesce((tgt.config ->> 'multiple')::boolean, false))) then
      return private.erp_auto_p('rule_fill', v_fid); end if;
    v_seen := v_seen || tgt.id;
    for s in select x from jsonb_array_elements(fl -> 'from') x loop
      if s ->> 't' = 'field' then
        select * into sf from public.erp_fields f
         where f.id = nullif(s ->> 'field_id', '')::uuid and f.table_id = a.table_id and f.company_id = a.company_id;
        if not found or not private.erp_auto_copies(tgt, sf) then return private.erp_auto_p('rule_fill', tgt.id); end if;
        -- a copied link into a row that many created rows share needs the target link's other end to allow several
        if tgt.type = 'link' and (v_has_names or a.kind = 'update') then
          select * into v_back from public.erp_fields f where f.id = private.erp_auto_link_back(tgt.id);
          if not found or not coalesce((v_back.config ->> 'multiple')::boolean, false) then
            return private.erp_auto_p('rule_fill', tgt.id); end if;
        end if;
      elsif s ->> 't' = 'fixed' then
        v_val := s -> 'value';
        if tgt.type = 'link' or v_val is null or jsonb_typeof(v_val) = 'null' or v_val in ('""'::jsonb, '[]'::jsonb, '{}'::jsonb) then
          return private.erp_auto_p('rule_fill', tgt.id); end if;
        begin
          v_cell := private.erp_cell(tgt, v_val, v_val);
        exception when sqlstate '22023' then
          return private.erp_auto_p('rule_fill', tgt.id);
        end;
        if v_cell is null and tgt.type <> 'checkbox' then return private.erp_auto_p('rule_fill', tgt.id); end if;
        if tgt.type = 'person' and exists (
             select 1 from jsonb_array_elements_text(case when jsonb_typeof(v_val) = 'array' then v_val else jsonb_build_array(v_val) end) x(pid)
              where not exists (select 1 from public.profiles pr where pr.id::text = x.pid and pr.company_id = a.company_id)) then
          return private.erp_auto_p('rule_fill', tgt.id); end if;
      elsif s ->> 't' = 'actor' then
        if tgt.type <> 'person' then return private.erp_auto_p('rule_fill', tgt.id); end if;
      elsif s ->> 't' = 'today' then
        if tgt.type <> 'date' then return private.erp_auto_p('rule_fill', tgt.id); end if;
      elsif s ->> 't' = 'name' then
        if a.kind <> 'create' or tgt.type <> 'text' then return private.erp_auto_p('rule_fill', tgt.id); end if;
      else
        return private.erp_auto_p('rule_fill', tgt.id);
      end if;
    end loop;
  end loop;

  -- ---- money needs its currency; a City needs its Province (same rule)
  for fl in select x from jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) x loop
    select * into tgt from public.erp_fields f where f.id = (fl ->> 'field_id')::uuid;
    if tgt.type = 'money' then
      v_cur := tgt.config ->> 'currency_field_id';
      for s in select x from jsonb_array_elements(fl -> 'from') x where x ->> 't' = 'field' loop
        select * into sf from public.erp_fields f where f.id = (s ->> 'field_id')::uuid;
        v_scur := sf.config ->> 'currency_field_id';
        if v_cur is null or v_scur is null or not exists (
             select 1 from jsonb_array_elements(a.action -> 'fills') fq, jsonb_array_elements(fq -> 'from') sq
              where fq ->> 'field_id' = v_cur and sq ->> 't' = 'field' and sq ->> 'field_id' = v_scur) then
          return private.erp_auto_p('rule_money', tgt.id); end if;
      end loop;
    elsif tgt.type = 'city' then
      if not (tgt.config ->> 'province_field_id' = any (select (fq ->> 'field_id') from jsonb_array_elements(a.action -> 'fills') fq)) then
        return private.erp_auto_p('rule_fill', tgt.id); end if;
    end if;
  end loop;

  -- ---- keep up to date (A26, A27)
  for fl in select x from jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) x
             where x -> 'keep' = 'true'::jsonb loop
    select * into tgt from public.erp_fields f where f.id = (fl ->> 'field_id')::uuid;
    if a.kind <> 'create'
       or not exists (select 1 from jsonb_array_elements(fl -> 'from') x where x ->> 't' in ('field', 'name'))
       or exists (select 1 from jsonb_array_elements(fl -> 'from') x where x ->> 't' in ('actor', 'today'))
       or exists (select 1 from jsonb_array_elements(a.action -> 'fills') o join public.erp_fields g on g.id = (o ->> 'field_id')::uuid
                   where private.erp_auto_group(g) = private.erp_auto_group(tgt) and o -> 'keep' is distinct from 'true'::jsonb) then
      return private.erp_auto_p('rule_keep', tgt.id); end if;
  end loop;

  if not p_chain then return null; end if;

  -- ---- A17: rules may not set each other off. Writers = fills; watchers = triggers. Every active rule and this one.
  select array_agg(distinct q.label), min(q.fid::text)::uuid into v_names, v_fid from (
    select private.erp_automation_label(r.id) as label, (fx ->> 'field_id')::uuid as fid
      from public.erp_automations r,
           jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) fx
     where r.company_id = a.company_id and (r.active or r.id = a.id)
       and r.trigger ->> 'field_id' = fx ->> 'field_id' and private.erp_auto_hits(fx, r.trigger)
    union all
    select private.erp_automation_label(w.id), (a.trigger ->> 'field_id')::uuid
      from public.erp_automations w,
           jsonb_array_elements(case when jsonb_typeof(w.action -> 'fills') = 'array' then w.action -> 'fills' else '[]'::jsonb end) fx
     where w.company_id = a.company_id and (w.active or w.id = a.id)
       and fx ->> 'field_id' = a.trigger ->> 'field_id' and private.erp_auto_hits(fx, a.trigger)) q;
  if v_names is not null then return private.erp_auto_p('rule_chain', v_fid, v_names); end if;

  -- ---- A18: a create rule's trigger default is not one of its values (a checkbox: only a default of true)
  if a.kind = 'create' then
    v_val := tf.config -> 'default';
    if (tf.type = 'single_select' and jsonb_typeof(v_val) = 'string' and v_vals ? (v_val #>> '{}'))
       or (tf.type = 'checkbox' and v_val = 'true'::jsonb and v_vals = 'true'::jsonb) then
      return private.erp_auto_p('rule_default', tf.id); end if;
  end if;
  return null;
end; $$;

CREATE OR REPLACE FUNCTION public.app_erp_save_automation(p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_id uuid; v_old public.erp_automations; v_exists boolean;
  v_tid uuid; v_tt uuid; v_tbl public.erp_tables; v_kind text; v_fa text; v_en text; v_ask boolean; v_pos int; v_ver int;
  v_sh jsonb; v_trig jsonb; v_act jsonb; v_pf uuid; v_pft text; v_content boolean; v_oldj jsonb; v_new jsonb; v_active boolean;
  v_in_act jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p ->> 'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_id := coalesce(nullif(p ->> 'id', '')::uuid, gen_random_uuid());
    -- peek (no lock yet) to learn which tables and modules to lock
    select * into v_old from public.erp_automations where id = v_id;
    v_exists := found;
    if v_exists and v_old.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
    if v_exists then
      if p ? 'table_id' and nullif(p ->> 'table_id', '')::uuid is distinct from v_old.table_id then
        perform private.erp_invalid('bad_value'); end if;
      v_tid := v_old.table_id;
    else
      v_tid := nullif(p ->> 'table_id', '')::uuid;
    end if;
    v_kind := case when p ? 'kind' then p ->> 'kind' else v_old.kind end;
    if v_kind is null or v_kind not in ('create', 'fill', 'update') then perform private.erp_invalid('bad_value'); end if;
    v_in_act := case when p ? 'action' then p -> 'action' else v_old.action end;
    v_tt := case when v_kind in ('create', 'update') and jsonb_typeof(v_in_act) = 'object' then private.erp_auto_uuid(v_in_act -> 'target_table_id') end;
    perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    -- locks: modules (share), then both tables (update), then the rule row
    perform 1 from public.erp_modules m
     where m.company_id = v_co and m.id in (select t.module_id from public.erp_tables t where t.id in (v_tid, coalesce(v_tt, v_tid)))
     order by m.id for share;
    perform private.erp_lock_tables(array[v_tid, v_tt], null);
    select * into v_tbl from public.erp_tables where id = v_tid and company_id = v_co;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    select * into v_old from public.erp_automations where id = v_id for update;
    v_exists := found;
    if v_exists and (v_old.company_id <> v_co or v_old.table_id <> v_tid) then
      raise exception 'erp: forbidden' using errcode = '42501'; end if;

    v_fa := case when p ? 'name_fa' then nullif(btrim(coalesce(p ->> 'name_fa', '')), '') else v_old.name_fa end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p ->> 'name_en', '')), '') else v_old.name_en end;
    if v_en is null then perform private.erp_invalid('name_required'); end if;
    if char_length(v_fa) > 80 or char_length(v_en) > 80 then perform private.erp_invalid('too_long'); end if;
    v_active := case when v_exists then v_old.active else true end;
    if v_active and exists (select 1 from public.erp_automations o
                             where o.table_id = v_tid and o.active and o.id <> v_id
                               and (private.erp_name_key(o.name_fa) = any (array_remove(array[private.erp_name_key(v_fa), private.erp_name_key(v_en)], ''))
                                    or private.erp_name_key(o.name_en) = any (array_remove(array[private.erp_name_key(v_fa), private.erp_name_key(v_en)], '')))) then
      perform private.erp_invalid('name_taken'); end if;
    if p ? 'ask' and jsonb_typeof(p -> 'ask') <> 'boolean' then perform private.erp_invalid('bad_value'); end if;
    v_ask := case when v_kind = 'update' then true when p ? 'ask' then (p ->> 'ask')::boolean when v_exists then v_old.ask else true end;
    if not v_exists and not (p ? 'trigger' and p ? 'action') then perform private.erp_invalid('bad_value'); end if;
    v_sh := private.erp_automation_shape(v_kind, case when p ? 'trigger' then p -> 'trigger' else v_old.trigger end, v_in_act);
    v_trig := v_sh -> 'trigger'; v_act := v_sh -> 'action';

    -- a create rule fills the target's primary field with the new name when it is a text field and nothing else fills it
    if v_kind = 'create' and v_tt is not null then
      select t.primary_field_id, pf.type into v_pf, v_pft from public.erp_tables t
        left join public.erp_fields pf on pf.id = t.primary_field_id where t.id = v_tt and t.company_id = v_co;
      if v_pf is not null and v_pft = 'text'
         and not exists (select 1 from jsonb_array_elements(v_act -> 'fills') f where f ->> 'field_id' = v_pf::text) then
        v_act := jsonb_set(v_act, '{fills}', (v_act -> 'fills') || jsonb_build_array(
          jsonb_build_object('field_id', v_pf, 'from', jsonb_build_array(jsonb_build_object('t', 'name')))));
      end if;
    end if;

    if v_exists then
      v_pos := case when nullif(p ->> 'position', '') is not null then (p ->> 'position')::int else v_old.position end;
      v_content := (v_kind, v_fa, v_en, v_trig, v_act, v_ask)
        is distinct from (v_old.kind, v_old.name_fa, v_old.name_en, v_old.trigger, v_old.action, v_old.ask);
      v_oldj := private.erp_automation_json(v_id);
      if not v_content and v_pos = v_old.position then
        perform private.erp_op_put(v_op, 'save_automation', v_oldj);
        return v_oldj;
      end if;
      v_ver := v_old.version + case when v_content then 1 else 0 end;
      update public.erp_automations set kind = v_kind, name_fa = v_fa, name_en = v_en, trigger = v_trig, action = v_act,
        ask = v_ask, position = v_pos, version = v_ver, updated_at = now(), updated_by = auth.uid()
       where id = v_id;
    else
      if (select count(*) from public.erp_automations where table_id = v_tid) >= 20 then
        perform private.erp_invalid('too_many_rules'); end if;
      v_pos := (select coalesce(max(position), -1) + 1 from public.erp_automations where table_id = v_tid);
      v_ver := 1;
      insert into public.erp_automations(id, company_id, table_id, kind, name_fa, name_en, trigger, action, ask, active,
          version, position, created_by, updated_by)
        values (v_id, v_co, v_tid, v_kind, v_fa, v_en, v_trig, v_act, v_ask, true, 1, v_pos, auth.uid(), auth.uid());
    end if;
    -- the stored rule is what gets checked (A17 includes the rule itself)
    perform private.erp_automation_check(v_id, v_active);
    v_new := private.erp_automation_json(v_id);
    perform private.erp_log('automation', v_id, v_tid, null, null, case when v_exists then 'update' else 'create' end,
      v_ver, v_oldj, v_new, v_op);
    perform private.erp_op_put(v_op, 'save_automation', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

CREATE OR REPLACE FUNCTION public.app_erp_retire_automation(p_id uuid, p_active boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_a public.erp_automations; v_tt uuid; v_tbl public.erp_tables; v_oldj jsonb; v_ver int;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p_active is null then perform private.erp_invalid('bad_value'); end if;
  select * into v_a from public.erp_automations where id = p_id;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_a.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_tt := case when v_a.kind in ('create', 'update') then nullif(v_a.action ->> 'target_table_id', '')::uuid end;
  perform 1 from public.erp_modules m
   where m.company_id = v_co and m.id in (select t.module_id from public.erp_tables t where t.id in (v_a.table_id, coalesce(v_tt, v_a.table_id)))
   order by m.id for share;
  perform private.erp_lock_tables(array[v_a.table_id, v_tt], null);
  select * into v_a from public.erp_automations where id = p_id for update;
  if v_a.active = p_active then return; end if;
  if p_active then
    select * into v_tbl from public.erp_tables where id = v_a.table_id;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    if exists (select 1 from public.erp_automations o
                where o.table_id = v_a.table_id and o.active and o.id <> p_id
                  and (private.erp_name_key(o.name_fa) = any (array_remove(array[private.erp_name_key(v_a.name_fa), private.erp_name_key(v_a.name_en)], ''))
                       or private.erp_name_key(o.name_en) = any (array_remove(array[private.erp_name_key(v_a.name_fa), private.erp_name_key(v_a.name_en)], '')))) then
      perform private.erp_invalid('name_taken'); end if;
  end if;
  v_oldj := private.erp_automation_json(p_id);
  update public.erp_automations set active = p_active, version = version + 1, updated_at = now(), updated_by = auth.uid()
   where id = p_id returning version into v_ver;
  if p_active then perform private.erp_automation_check(p_id, true); end if;
  perform private.erp_log('automation', p_id, v_a.table_id, null, null, case when p_active then 'restore' else 'retire' end,
    v_ver, v_oldj, private.erp_automation_json(p_id), null);
end; $$;

-- ================================================================ running
-- A save wakes the rules whose trigger or name list it sends, and the create rules with a kept copy of a field that it
-- sends or that a woken "fill" rule writes (A23).
create or replace function private.erp_auto_rules(p_saves jsonb)
returns setof public.erp_automations language sql stable security definer set search_path to '' as $$
  with woken as (
    select a.* from public.erp_automations a
     where a.active and a.company_id = private.erp_company()
       and exists (select 1 from jsonb_array_elements(p_saves) s
                    where a.table_id = (s->>'table_id')::uuid
                      and (s->'cells' ? (a.trigger->>'field_id') or s->'cells' ? (a.action->>'names_field_id')))
  ), written as (
    select (s->>'table_id')::uuid as tid, k.key as fid
      from jsonb_array_elements(p_saves) s
      cross join lateral jsonb_object_keys(case when jsonb_typeof(s->'cells') = 'object' then s->'cells' else '{}'::jsonb end) k(key)
     where not (s->>'new')::boolean
    union
    select w.table_id, fl->>'field_id' from woken w, jsonb_array_elements(w.action->'fills') fl where w.kind = 'fill'
  )
  select * from woken
  union all
  select a.* from public.erp_automations a
   where a.active and a.company_id = private.erp_company() and a.kind = 'create'
     and a.id not in (select w.id from woken w)
     and exists (select 1 from jsonb_array_elements(a.action->'fills') fl, jsonb_array_elements(fl->'from') s, written w
                  where fl->'keep' = 'true'::jsonb and w.tid = a.table_id
                    and w.fid = case s->>'t' when 'field' then s->>'field_id'
                      when 'name' then (select t.primary_field_id::text from public.erp_tables t where t.id = a.table_id) end);
$$;

CREATE OR REPLACE FUNCTION private.erp_auto_begin(p_saves jsonb, p_update uuid[] DEFAULT '{}'::uuid[], p_share uuid[] DEFAULT '{}'::uuid[]) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_rule_ids uuid[]; v_rules jsonb; v_old jsonb; v_sent jsonb;
  v_upd uuid[]; v_shr uuid[]; v_locked uuid[]; v_share_locked uuid[]; v_tid uuid; i int;
begin
  for i in 1..2 loop
    select array_agg(a.id), coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'version', a.version)), '[]')
      into v_rule_ids, v_rules from private.erp_auto_rules(p_saves) a;
    if i = 1 and v_rule_ids is null then return null; end if;

    v_upd := coalesce(p_update, '{}') || array(
      select (s->>'table_id')::uuid from jsonb_array_elements(p_saves) s
      union select (a.action->>'target_table_id')::uuid from public.erp_automations a
             where a.id = any(v_rule_ids) and a.kind in ('create', 'update'));
    v_shr := coalesce(p_share, '{}') || array(
      select (f.config->>'target_table_id')::uuid from public.erp_fields f
       where f.type = 'link' and f.company_id = v_co and (
         exists (select 1 from jsonb_array_elements(p_saves) s where (s->>'table_id')::uuid = f.table_id
                  and s->'cells' ? f.id::text)
         or exists (select 1 from public.erp_automations a, jsonb_array_elements(a.action->'fills') fl
                     where a.id = any(v_rule_ids) and (fl->>'field_id')::uuid = f.id)));
    if i = 2 then
      if not (v_upd <@ v_locked and v_shr <@ v_share_locked) then
        raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
      end if;
      exit;
    end if;
    v_locked := v_upd;
    v_share_locked := v_upd || v_shr;
    for v_tid in select distinct x from unnest(v_share_locked) x order by x loop
      if v_tid = any(v_upd) then
        perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co for no key update;
      else
        perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co for share;
      end if;
    end loop;
  end loop;

  select jsonb_object_agg(s->>'row', r.cells), jsonb_object_agg(s->>'row', s->'cells')
    into v_old, v_sent from jsonb_array_elements(p_saves) s
    left join public.erp_rows r on not (s->>'new')::boolean and r.id = (s->>'row')::uuid
      and r.company_id = v_co and r.table_id = (s->>'table_id')::uuid;
  return jsonb_build_object('rules', v_rules, 'old', v_old, 'sent', v_sent);
exception when deadlock_detected then
  raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
end; $$;

drop function private.erp_auto_values(public.erp_automations, public.erp_rows, text);
-- p_target: the existing row being written (kept copies and updates), so that a copied link also drops what is gone.
CREATE OR REPLACE FUNCTION private.erp_auto_values(a public.erp_automations, r public.erp_rows, p_name text, p_target uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  f public.erp_fields; src public.erp_fields; fl jsonb; s jsonb; v jsonb; v_cells jsonb := '{}';
  v_notes jsonb := '[]'; v_label jsonb; v_ids text[]; v_id text; v_item jsonb; v_match text;
  v_person public.profiles; v_link uuid[]; v_old uuid[];
begin
  for fl in select x from jsonb_array_elements(a.action->'fills') x loop
    select * into strict f from public.erp_fields where id = (fl->>'field_id')::uuid;
    v_label := private.erp_auto_named(f.name_fa, f.name_en);
    v_ids := '{}';
    for s in select x from jsonb_array_elements(fl->'from') x loop
      case s->>'t'
        when 'actor' then v := to_jsonb(auth.uid());
        when 'today' then v := to_jsonb((now() at time zone 'Asia/Tehran')::date);
        when 'name' then v := to_jsonb(p_name);
        when 'fixed' then v := s->'value';
        when 'field' then
          select * into strict src from public.erp_fields where id = (s->>'field_id')::uuid;
          v := r.cells->src.id::text;
          if src.type = 'auto_number' then
            v := to_jsonb(r.auto_no::text);
          elsif src.type = 'link' then
            v_link := private.erp_link_side(src, r.id);
            if (f.config->>'owner')::boolean then
              v := to_jsonb(v_link);
            else
              v_old := case when a.kind = 'fill' then private.erp_link_side(f, r.id)
                when p_target is not null then private.erp_link_side(f, p_target) else '{}'::uuid[] end;
              v := jsonb_build_object('added', v_link, 'removed',
                array(select u from unnest(v_old) u where u <> all(v_link)));
            end if;
          elsif src.type in ('single_select', 'multi_select') and v is not null then
            for v_id in select x from jsonb_array_elements_text(
                case when jsonb_typeof(v) = 'array' then v else jsonb_build_array(v) end) x loop
              select o into v_item from jsonb_array_elements(src.config->'options') o where o->>'id' = v_id;
              select o->>'id' into v_match from jsonb_array_elements(f.config->'options') o
               where (o->>'active')::boolean and exists (
                 select 1 from unnest(array[v_item->>'name_en', v_item->>'name_fa']) n
                  where nullif(n, '') is not null and private.erp_name_key(n) in
                    (private.erp_name_key(o->>'name_en'), private.erp_name_key(o->>'name_fa')))
               limit 1;
              if v_match is null then
                v_notes := v_notes || jsonb_build_object('k','no_option','field',v_label,
                  'value',coalesce(v_item->>'name_fa', v_item->>'name_en', v_id));
              elsif v_match <> all(v_ids) then v_ids := v_ids || v_match;
              end if;
            end loop;
            v := case when f.type = 'single_select' then to_jsonb(v_ids[1])
                      when cardinality(v_ids) > 0 then to_jsonb(v_ids) end;
          end if;
      end case;
      if f.type = 'person' and v is not null then
        for v_id in select x from jsonb_array_elements_text(
            case when jsonb_typeof(v) = 'array' then v else jsonb_build_array(v) end) x loop
          select * into v_person from public.profiles pr where pr.id = v_id::uuid and pr.company_id = a.company_id;
          if not found then perform private.erp_invalid('bad_person', f.id); end if;
          if not v_person.active then
            v_notes := v_notes || jsonb_build_object('k','inactive_person','field',v_label,'value',v_person.full_name);
          elsif v_person.id::text <> all(v_ids) then v_ids := v_ids || v_person.id::text;
          end if;
        end loop;
      end if;
    end loop;
    if f.type = 'person' then
      v := case when cardinality(v_ids) = 0 then null
                when (f.config->>'multiple')::boolean then to_jsonb(v_ids) else to_jsonb(v_ids[1]) end;
    end if;
    v_cells := v_cells || jsonb_build_object(f.id::text, v);
  end loop;

  if a.kind = 'create' then
    select * into strict f from public.erp_fields where id = (a.action->>'link_field_id')::uuid;
    v_cells := v_cells || jsonb_build_object(f.id::text, case when (f.config->>'owner')::boolean
      then jsonb_build_array(r.id) else jsonb_build_object('added',jsonb_build_array(r.id),'removed','[]'::jsonb) end);
    select pf.* into f from public.erp_tables t join public.erp_fields pf on pf.id = t.primary_field_id
     where t.id = (a.action->>'target_table_id')::uuid;
    if f.type = 'text' and not (v_cells ? f.id::text) then
      v_cells := v_cells || jsonb_build_object(f.id::text, p_name);
    end if;
  end if;
  return jsonb_build_object('cells',v_cells,'notes',v_notes);
end; $$;

CREATE OR REPLACE FUNCTION private.erp_auto_events(p_ctx jsonb, p_rows uuid[]) RETURNS TABLE(rule_id uuid, source_id uuid, reached boolean, trigger_value jsonb)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  with candidates as (
    select a.id, r.id as rid, a.kind, a.position, i.ord, a.trigger->'values' as vals,
           f.config->'default' as def, (p_ctx->'sent'->r.id::text) ? f.id::text as sent,
           p_ctx->'old'->r.id::text = 'null'::jsonb as fresh,
           p_ctx->'old'->r.id::text->f.id::text as prev, r.cells->f.id::text as val
      from unnest(p_rows) with ordinality i(rid, ord)
      join public.erp_rows r on r.id = i.rid
      join public.erp_automations a on a.table_id = r.table_id and a.active
      join public.erp_fields f on f.id = (a.trigger->>'field_id')::uuid
     where p_ctx->'rules' @> jsonb_build_array(jsonb_build_object('id', a.id, 'version', a.version))
       and private.erp_auto_matches(a.trigger->'values', r.cells->f.id::text)
  )
  select id, rid, case when fresh then sent and val is not null and val is distinct from def
                       else not private.erp_auto_matches(vals, prev)
                            or (kind <> 'create' and val is distinct from prev) end,
         coalesce(val, 'false'::jsonb)
    from candidates
   where not fresh or (sent and val is not null and val is distinct from def)
   order by array_position(array['fill', 'update', 'create'], kind), ord, position, id;
$$;

-- Returns {created?: [...], updated?: [...]}; the save functions merge it into their result.
CREATE OR REPLACE FUNCTION private.erp_automate(p_ctx jsonb, p_rows uuid[], p_confirm text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  a public.erp_automations; r public.erp_rows; tf public.erp_fields; st public.erp_tables; tt public.erp_tables;
  ev record; v_input jsonb; v_opt jsonb; v_names jsonb; v_notes jsonb; item jsonb;
  v_jobs jsonb := '[]'; v_public jsonb := '[]'; v_ask boolean := false; v_token text;
  v_taken jsonb := '{}'; v_key text; v_created jsonb := '[]'; v_row public.erp_rows;
  v_det text; v_cause jsonb; v_field jsonb; v_target uuid;
  v_events jsonb; v_keys text[]; v_go text[]; v_cells jsonb; v_title text; run record; v_updated jsonb := '[]'; tr public.erp_rows;
  v_stay jsonb; v_linked uuid[];
begin
  if p_ctx is null then return '{}'; end if;
  select coalesce(jsonb_agg(to_jsonb(e) order by e.o), '[]') into v_events
    from private.erp_auto_events(p_ctx, p_rows) with ordinality e(rule_id, source_id, reached, trigger_value, o);

  -- 1. fill
  for ev in select * from jsonb_to_recordset(v_events) as e(rule_id uuid, source_id uuid, reached boolean) loop
    select * into strict a from public.erp_automations where id = ev.rule_id;
    if a.kind <> 'fill' or not ev.reached then continue; end if;
    select * into strict r from public.erp_rows where id = ev.source_id;
    select * into strict st from public.erp_tables where id = r.table_id;
    v_target := st.id;
    v_input := private.erp_auto_values(a, r, null);
    perform set_config('erp.automation_id',a.id::text,true);
    perform private.erp_row_save(r.id, r.version, st.schema_version, v_input->'cells', null);
    perform set_config('erp.automation_id','',true);
  end loop;

  -- 2. keep up to date (A22-A28): the rows each rule created follow the source fields this save changed
  for a in select x.* from public.erp_automations x
            where x.active and x.kind = 'create' and x.action->'fills' @> '[{"keep":true}]'
              and p_ctx->'rules' @> jsonb_build_array(jsonb_build_object('id', x.id, 'version', x.version))
            order by x.position, x.id loop
    v_target := (a.action->>'target_table_id')::uuid;
    for r in select x.* from public.erp_rows x where x.id = any(p_rows) and x.table_id = a.table_id
                and jsonb_typeof(p_ctx->'old'->x.id::text) = 'object' order by x.id loop
      select * into strict st from public.erp_tables where id = r.table_id;
      v_keys := array(
        select distinct private.erp_auto_group(f)
          from jsonb_array_elements(a.action->'fills') fl join public.erp_fields f on f.id = (fl->>'field_id')::uuid
          cross join lateral jsonb_array_elements(fl->'from') s
          join public.erp_fields src on src.id = case s->>'t' when 'field' then (s->>'field_id')::uuid when 'name' then st.primary_field_id end
         where fl->'keep' = 'true'::jsonb
           and case when src.type = 'link' then (p_ctx->'sent'->r.id::text) ? src.id::text
                    else (p_ctx->'old'->r.id::text->src.id::text) is distinct from (r.cells->src.id::text) end);
      if cardinality(v_keys) = 0 then continue; end if;
      v_title := coalesce(nullif(btrim(r.cells->>st.primary_field_id::text), ''), '#' || r.auto_no::text);
      select private.erp_link_side(bk, r.id) into v_linked from public.erp_fields lf
        join public.erp_fields bk on bk.id = (lf.config->>'reverse_field_id')::uuid where lf.id = (a.action->>'link_field_id')::uuid;
      for run in select u.created_row, u.name_id from public.erp_automation_runs u join public.erp_rows cr on cr.id = u.created_row
                  where u.automation_id = a.id and u.source_row = r.id and cr.deleted_at is null
                    and u.created_row = any(v_linked) order by u.created_row loop
        v_go := array(select k from unnest(v_keys) k where k <> all(private.erp_auto_hand(run.created_row)));
        if cardinality(v_go) = 0 then continue; end if;
        v_input := private.erp_auto_values(a, r, v_title, run.created_row);
        select jsonb_object_agg(f.id, v_input->'cells'->f.id::text) into v_cells
          from jsonb_array_elements(a.action->'fills') fl join public.erp_fields f on f.id = (fl->>'field_id')::uuid
         where fl->'keep' = 'true'::jsonb and private.erp_auto_group(f) = any(v_go)
           and not (fl->'from' @> '[{"t":"name"}]' and (run.name_id is not null or v_title is null))
           -- a value that can't be carried over (no such option, inactive person) leaves the old one: nobody is asked here
           and not (coalesce(v_input->'cells'->f.id::text, 'null'::jsonb) = 'null'::jsonb
                    and v_input->'notes' @> jsonb_build_array(jsonb_build_object('field', private.erp_auto_named(f.name_fa, f.name_en))));
        if v_cells is null then continue; end if;
        perform set_config('erp.automation_id',a.id::text,true);
        perform private.erp_row_save(cr.id, cr.version, t.schema_version, v_cells, null)
          from public.erp_rows cr join public.erp_tables t on t.id = cr.table_id where cr.id = run.created_row;
        perform set_config('erp.automation_id','',true);
      end loop;
    end loop;
  end loop;

  -- 3. plan the updates and creations, ask once
  for ev in select * from jsonb_to_recordset(v_events) as e(rule_id uuid, source_id uuid, reached boolean, trigger_value jsonb) loop
    select * into strict a from public.erp_automations where id = ev.rule_id;
    select * into strict r from public.erp_rows where id = ev.source_id;
    select * into strict st from public.erp_tables where id = r.table_id;
    v_target := coalesce((a.action->>'target_table_id')::uuid, st.id);
    if a.kind = 'fill' then continue; end if;

    select * into strict tt from public.erp_tables where id = v_target;
    v_names := '[]'; v_notes := '[]';
    if a.kind = 'update' then
      if not ev.reached then continue; end if;
      v_stay := '[]';
      for tr in select x.* from public.erp_fields lf
                  join public.erp_fields bk on bk.id = (lf.config->>'reverse_field_id')::uuid
                  cross join lateral unnest(private.erp_link_side(bk, r.id)) with ordinality l(id, o)
                  join public.erp_rows x on x.id = l.id and x.table_id = tt.id and x.deleted_at is null
                 where lf.id = (a.action->>'link_field_id')::uuid order by l.o loop
        v_input := private.erp_auto_values(a, r, null, tr.id);
        v_cells := private.erp_auto_diff(tr, v_input->'cells');
        if v_cells = '{}'::jsonb then continue; end if;
        -- a row its own table calls finished is left alone (A29)
        if tt.work #> '{finished,options}' ? (tr.cells->>(tt.work #>> '{finished,field_id}')) then
          v_stay := v_stay || jsonb_build_object('k','finished','value',private.erp_row_title(tr.id));
          continue;
        end if;
        v_names := v_names || jsonb_build_array(private.erp_row_title(tr.id));
        v_notes := v_input->'notes';
        v_jobs := v_jobs || jsonb_build_object('op','update','rule',a.id,'version',a.version,'source',r.id,'target',tt.id,
          'row',tr.id,'cells',v_cells,'notes',v_notes);
      end loop;
      v_notes := v_notes || v_stay;
    else
    for item in select x from private.erp_auto_names(a, r, p_ctx->'old'->r.id::text, ev.reached) x loop
      -- Two rules can select the same name in this very save, before any run exists.
      v_key := jsonb_build_array(r.id, coalesce(a.action->>'names_field_id',a.id::text), tt.id, item->>'id')::text;
      if v_taken ? v_key then continue; end if;
      v_taken := v_taken || jsonb_build_object(v_key,true);
      v_input := private.erp_auto_values(a, r, item->>'text');
      v_names := v_names || jsonb_build_array(item->>'text');
      v_notes := v_input->'notes';
      v_jobs := v_jobs || jsonb_build_object('rule',a.id,'version',a.version,'source',r.id,'target',tt.id,
        'item',item,'cells',v_input->'cells','notes',v_notes);
    end loop;
    end if;
    if v_names = '[]'::jsonb then continue; end if;
    v_ask := v_ask or a.ask;
    select * into strict tf from public.erp_fields where id = (a.trigger->>'field_id')::uuid;
    if tf.type = 'checkbox' then v_opt := ev.trigger_value;
    else
      select private.erp_auto_named(o->>'name_fa',o->>'name_en') into v_opt
        from jsonb_array_elements(tf.config->'options') o where o->'id' = ev.trigger_value;
    end if;
    v_public := v_public || jsonb_build_object(
      'op',a.kind,'rule',private.erp_auto_named(a.name_fa,a.name_en),'why',case when ev.reached then 'reached' else 'names' end,
      'source',jsonb_build_object('table',private.erp_auto_named(st.name_fa,st.name_en),
        'auto_no',r.auto_no,'title',private.erp_row_title(r.id)),
      'trigger',jsonb_build_object('field',private.erp_auto_named(tf.name_fa,tf.name_en),'value',v_opt),
      'target',private.erp_auto_named(tt.name_fa,tt.name_en),'names',v_names,'notes',v_notes);
  end loop;

  if v_ask then
    -- Include the displayed source number and labels. If the caller didn't supply
    -- an id for its new parent, its temporary UUID changes on every attempt.
    v_token := md5(replace(jsonb_build_array(v_jobs,v_public)::text,
      coalesce(p_ctx->>'generated','<new>'), '<new>'));
    if p_confirm is distinct from v_token then
      raise exception 'erp: confirm' using errcode = 'PT409',
        detail = jsonb_build_object('token',v_token,'creates',v_public)::text;
    end if;
  end if;

  for item in select x from jsonb_array_elements(v_jobs) x loop
    select * into strict a from public.erp_automations where id = (item->>'rule')::uuid;
    v_target := (item->>'target')::uuid;
    perform set_config('erp.automation_id',a.id::text,true);
    if item->>'op' = 'update' then
      perform private.erp_row_save(x.id, x.version, t.schema_version, item->'cells', null)
        from public.erp_rows x join public.erp_tables t on t.id = x.table_id where x.id = (item->>'row')::uuid;
      perform set_config('erp.automation_id','',true);
      select * into strict v_row from public.erp_rows where id = (item->>'row')::uuid;
      v_updated := v_updated || jsonb_build_object('id',v_row.id,'table_id',v_target,
        'title',private.erp_row_title(v_row.id),'auto_no',v_row.auto_no,
        'p',v_row.cells->(select t.primary_field_id::text from public.erp_tables t where t.id = v_target));
      continue;
    end if;
    v_input := private.erp_row_create(v_target, null, item->'cells', null);
    select * into strict v_row from public.erp_rows where id = (v_input->>'id')::uuid;
    insert into public.erp_automation_runs(company_id,automation_id,source_row,names_field_id,name_id,
      target_table_id,created_row,actor)
    values(a.company_id,a.id,(item->>'source')::uuid,(a.action->>'names_field_id')::uuid,
      (item->'item'->>'id')::uuid,v_target,v_row.id,auth.uid());
    perform set_config('erp.automation_id','',true);
    v_created := v_created || jsonb_build_object('id',v_row.id,'table_id',v_target,
      'title',private.erp_row_title(v_row.id),'auto_no',v_row.auto_no,
      'p',v_row.cells->(select t.primary_field_id::text from public.erp_tables t where t.id = v_target));
  end loop;
  return case when v_created <> '[]'::jsonb then jsonb_build_object('created',v_created) else '{}'::jsonb end
      || case when v_updated <> '[]'::jsonb then jsonb_build_object('updated',v_updated) else '{}'::jsonb end;
exception
  when sqlstate 'PT409' or read_only_sql_transaction then raise;
  when deadlock_detected then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
  when others then
    get stacked diagnostics v_det = pg_exception_detail;
    v_cause := '{"reason":"bad_value"}';
    if sqlstate = '22023' and sqlerrm = 'erp: invalid input' and nullif(v_det,'') is not null then
      v_cause := v_det::jsonb;
    end if;
    if v_cause->>'reason' = 'row_needs_name' then raise; end if;
    if not private.erp_can(v_target,'view') then v_cause := v_cause - 'names' - 'conflicts'; end if;
    select private.erp_auto_named(f.name_fa,f.name_en) into v_field from public.erp_fields f
     where f.id = (v_cause->>'field_id')::uuid and f.company_id = a.company_id;
    raise exception 'erp: invalid input' using errcode = '22023',
      detail = jsonb_build_object('reason','automation','names',jsonb_build_array(coalesce(a.name_fa,a.name_en)),
        'cause',v_cause,'cause_field',v_field)::text;
end; $$;

CREATE OR REPLACE FUNCTION public.app_erp_create_row(p_table uuid, p_id uuid DEFAULT NULL::uuid, p_cells jsonb DEFAULT '{}'::jsonb, p_client_op uuid DEFAULT NULL::uuid, p_confirm text DEFAULT NULL::text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare   v_out jsonb; v_ctx jsonb; v_created jsonb; v_generated boolean := p_id is null;
begin
  if private.erp_company() is null or not private.erp_can(p_table, 'edit') then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  p_id := coalesce(p_id, gen_random_uuid());
  v_ctx := private.erp_auto_begin(jsonb_build_array(jsonb_build_object(
    'row',p_id,'table_id',p_table,'new',true,'cells',p_cells)));
  if v_ctx is null then return private.erp_row_create(p_table, p_id, p_cells, p_client_op); end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  perform private.erp_row_create(p_table, p_id, p_cells, p_client_op);
  if v_generated then v_ctx := v_ctx || jsonb_build_object('generated',p_id); end if;
  v_created := private.erp_automate(v_ctx, array[p_id], p_confirm);
  select private.erp_row_out(r) into v_out from public.erp_rows r where r.id = p_id;
  v_out := v_out || v_created;
  if p_client_op is not null then
    update public.erp_ops o set result = v_out where o.company_id = private.erp_company()
       and o.client_op = p_client_op and o.actor = auth.uid();
  end if;
  return v_out;
end; $$;

CREATE OR REPLACE FUNCTION public.app_erp_save_row(p_row uuid, p_base_version integer, p_schema_version integer, p_cells jsonb, p_client_op uuid DEFAULT NULL::uuid, p_confirm text DEFAULT NULL::text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_table uuid;
  v_out jsonb; v_ctx jsonb; v_created jsonb;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select r.table_id into v_table from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can(v_table, 'edit') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  v_ctx := private.erp_auto_begin(jsonb_build_array(jsonb_build_object(
    'row',p_row,'table_id',v_table,'new',false,'cells',p_cells)));
  if v_ctx is null then return private.erp_row_save(p_row, p_base_version, p_schema_version, p_cells, p_client_op); end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  perform private.erp_row_save(p_row, p_base_version, p_schema_version, p_cells, p_client_op);
  v_created := private.erp_automate(v_ctx, array[p_row], p_confirm);
  select private.erp_row_out(r) into v_out from public.erp_rows r where r.id = p_row;
  v_out := v_out || v_created;
  if p_client_op is not null then
    update public.erp_ops o set result = v_out where o.company_id = private.erp_company()
       and o.client_op = p_client_op and o.actor = auth.uid();
  end if;
  return v_out;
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
  if v_ctx is null and v_n > 0 then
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

-- ================================================================ grants
revoke all on function private.erp_auto_group(public.erp_fields) from public, anon, authenticated;
revoke all on function private.erp_auto_hand(uuid) from public, anon, authenticated;
revoke all on function private.erp_auto_diff(public.erp_rows, jsonb) from public, anon, authenticated;
revoke all on function private.erp_auto_values(public.erp_automations, public.erp_rows, text, uuid) from public, anon, authenticated;
