-- FR-105 addition (spec §14, owner test of 2026-12-17): a rule can start when any field is filled in, changes or is
-- cleared (D22); update rules may also change finished rows (D23); a save says which finished rows stayed (D24).
-- Function bodies are those of 20261216120001 with the marked changes. Stored rules keep their shape.

-- ================================================================ helpers
-- trigger.values that is a moment, not a value: "filled" | "changed" | "cleared".
create function private.erp_auto_moment(p_values jsonb) returns boolean
language sql immutable set search_path to '' as $$
  select coalesce(p_values in ('"filled"'::jsonb, '"changed"'::jsonb, '"cleared"'::jsonb), false);
$$;

create function private.erp_auto_blank(p jsonb) returns jsonb
language sql immutable set search_path to '' as $$
  select case when p in ('null'::jsonb, '""'::jsonb, '[]'::jsonb) then null else p end;
$$;

-- What a rule compares: the cell, or the linked rows in a fixed order (links are not in cells). Null = empty.
create function private.erp_auto_value(f public.erp_fields, r public.erp_rows) returns jsonb
language sql stable security definer set search_path to '' as $$
  select private.erp_auto_blank(case when f.type = 'link'
    then (select jsonb_agg(u order by u) from unnest(private.erp_link_side(f, r.id)) u)
    else r.cells -> f.id::text end);
$$;

-- Every field a rule writes, with the fill that does it (A43). The link of a create rule, the other end of a filled
-- link, and a city that a filled province clears have no fill of their own and count as a copy.
create function private.erp_auto_writes(a public.erp_automations) returns table(field_id uuid, fill jsonb)
language sql stable security definer set search_path to '' as $$
  with fills as (
    select (x ->> 'field_id')::uuid as fid, x
      from jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) x
  ), extra as (
    select nullif(a.action ->> 'link_field_id', '')::uuid as fid where a.kind = 'create'
    union select private.erp_auto_link_back(nullif(a.action ->> 'link_field_id', '')::uuid) where a.kind = 'create'
    union select private.erp_auto_link_back(fills.fid) from fills
    union select c.id from fills join public.erp_fields c on c.type = 'city' and c.config ->> 'province_field_id' = fills.fid::text
           where c.id not in (select f2.fid from fills f2 where f2.fid is not null)
  )
  select fills.fid, fills.x from fills
  union all select extra.fid, '{"from":[{"t":"field"}]}'::jsonb from extra where extra.fid is not null;
$$;

-- would this fill set the trigger off? A copy always may. A fixed value does when it is one of the trigger's values; for
-- "filled in" and "changes" every source does, for "is cleared" only a copy can.
create or replace function private.erp_auto_hits(p_fill jsonb, p_trigger jsonb) returns boolean
language sql immutable set search_path to '' as $$
  select exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_fill -> 'from') = 'array' then p_fill -> 'from' else '[]'::jsonb end) s
                  where s ->> 't' = 'field'
                     or p_trigger -> 'values' in ('"filled"'::jsonb, '"changed"'::jsonb)
                     or (s ->> 't' = 'fixed'
                         and ((jsonb_typeof(s -> 'value') = 'string' and jsonb_typeof(p_trigger -> 'values') = 'array'
                               and p_trigger -> 'values' ? (s ->> 'value'))
                              or (jsonb_typeof(p_trigger -> 'values') = 'boolean' and p_trigger -> 'values' = s -> 'value'))));
$$;

-- ================================================================ shape, check
CREATE OR REPLACE FUNCTION private.erp_automation_shape(p_kind text, p_trigger jsonb, p_action jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_vals jsonb; v_fills jsonb := '[]'::jsonb; v_act jsonb; fl jsonb; s jsonb; v_from jsonb; v_t text; v_n int := 0;
begin
  if jsonb_typeof(p_trigger) is distinct from 'object' or jsonb_typeof(p_action) is distinct from 'object' then
    perform private.erp_invalid('bad_value'); end if;
  v_vals := p_trigger -> 'values';
  if jsonb_typeof(v_vals) is distinct from 'boolean' and not private.erp_auto_moment(v_vals) then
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
  if p_action ? 'finished' and jsonb_typeof(p_action -> 'finished') not in ('boolean', 'null') then perform private.erp_invalid('bad_value'); end if;
  if p_kind = 'update' and p_action -> 'finished' = 'true'::jsonb then v_act := v_act || '{"finished":true}'::jsonb; end if;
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
  if not found or not tf.active or tf.table_id <> a.table_id or tf.type in ('auto_number', 'lookup', 'rollup', 'formula',
       'created_at', 'created_by', 'updated_at', 'updated_by') then
    return private.erp_auto_p('rule_trigger', v_fid); end if;
  v_vals := a.trigger -> 'values';
  if tf.type = 'checkbox' then
    if jsonb_typeof(v_vals) is distinct from 'boolean' then return private.erp_auto_p('rule_trigger', tf.id); end if;
  elsif not private.erp_auto_moment(v_vals) then
    if tf.type <> 'single_select' or jsonb_typeof(v_vals) is distinct from 'array' or jsonb_array_length(v_vals) = 0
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

  -- ---- A17, A43: rules may not set each other off. Writers = erp_auto_writes; watchers = triggers. Every active rule and this one.
  select array_agg(distinct q.label), min(q.fid::text)::uuid into v_names, v_fid from (
    select private.erp_automation_label(r.id) as label, x.field_id as fid
      from public.erp_automations r, private.erp_auto_writes(a) x
     where r.company_id = a.company_id and (r.active or r.id = a.id)
       and r.trigger ->> 'field_id' = x.field_id::text and private.erp_auto_hits(x.fill, r.trigger)
    union all
    select private.erp_automation_label(w.id), x.field_id
      from public.erp_automations w, private.erp_auto_writes(w) x
     where w.company_id = a.company_id and (w.active or w.id = a.id)
       and x.field_id::text = a.trigger ->> 'field_id' and private.erp_auto_hits(x.fill, a.trigger)) q;
  if v_names is not null then return private.erp_auto_p('rule_chain', v_fid, v_names); end if;

  -- ---- A18: a create rule's trigger default is not one of its values (a checkbox: only a default of true)
  if a.kind = 'create' then
    v_val := tf.config -> 'default';
    if (tf.type = 'single_select' and jsonb_typeof(v_val) = 'string' and jsonb_typeof(v_vals) = 'array' and v_vals ? (v_val #>> '{}'))
       or (v_vals = '"filled"'::jsonb and private.erp_auto_blank(v_val) is not null)
       or (tf.type = 'checkbox' and v_val = 'true'::jsonb and v_vals = 'true'::jsonb) then
      return private.erp_auto_p('rule_default', tf.id); end if;
  end if;
  return null;
end; $$;

-- ================================================================ running
create or replace function private.erp_auto_rules(p_saves jsonb)
returns setof public.erp_automations language sql stable security definer set search_path to '' as $$
  with woken as (
    select a.* from public.erp_automations a
     where a.active and a.company_id = private.erp_company()
       and exists (select 1 from jsonb_array_elements(p_saves) s
                    where a.table_id = (s->>'table_id')::uuid
                      and (s->'cells' ? (a.trigger->>'field_id') or s->'cells' ? (a.action->>'names_field_id')
                           -- a new province clears the city (A42)
                           or s->'cells' ? (select f.config->>'province_field_id' from public.erp_fields f
                                             where f.id = (a.trigger->>'field_id')::uuid and f.type = 'city')))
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

  -- the old value of a watched link is kept too: links are not in cells (A41)
  select jsonb_object_agg(s->>'row', r.cells || coalesce((
           select jsonb_object_agg(f.id::text, private.erp_auto_value(f, r)) from public.erp_automations a
             join public.erp_fields f on f.id = (a.trigger->>'field_id')::uuid and f.type = 'link'
            where a.id = any(v_rule_ids) and a.table_id = r.table_id), '{}'::jsonb)), jsonb_object_agg(s->>'row', s->'cells')
    into v_old, v_sent from jsonb_array_elements(p_saves) s
    left join public.erp_rows r on not (s->>'new')::boolean and r.id = (s->>'row')::uuid
      and r.company_id = v_co and r.table_id = (s->>'table_id')::uuid;
  return jsonb_build_object('rules', v_rules, 'old', v_old, 'sent', v_sent);
exception when deadlock_detected then
  raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
end; $$;

-- reached = the save set the rule off. A row that is still at the value (or still filled in) comes too, for new names (A5).
CREATE OR REPLACE FUNCTION private.erp_auto_events(p_ctx jsonb, p_rows uuid[]) RETURNS TABLE(rule_id uuid, source_id uuid, reached boolean, trigger_value jsonb)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  with candidates as (
    select a.id, r.id as rid, a.kind, a.position, i.ord, a.trigger->'values' as vals,
           f.config->'default' as def, (p_ctx->'sent'->r.id::text) ? f.id::text as sent,
           p_ctx->'old'->r.id::text = 'null'::jsonb as fresh,
           private.erp_auto_blank(p_ctx->'old'->r.id::text->f.id::text) as prev, private.erp_auto_value(f, r) as val
      from unnest(p_rows) with ordinality i(rid, ord)
      join public.erp_rows r on r.id = i.rid
      join public.erp_automations a on a.table_id = r.table_id and a.active
      join public.erp_fields f on f.id = (a.trigger->>'field_id')::uuid
     where p_ctx->'rules' @> jsonb_build_array(jsonb_build_object('id', a.id, 'version', a.version))
  ), judged as (
    select c.*,
           case vals when '"changed"'::jsonb then val is distinct from prev
                     when '"filled"'::jsonb then val is not null and prev is null
                     when '"cleared"'::jsonb then val is null and prev is not null
                     else private.erp_auto_matches(vals, val) and (fresh or not private.erp_auto_matches(vals, prev)
                            or (kind <> 'create' and val is distinct from prev)) end as hit,
           case when private.erp_auto_moment(vals) then vals = '"filled"'::jsonb and val is not null
                else private.erp_auto_matches(vals, val) end as still
      from candidates c
     where not fresh or (sent and val is not null and val is distinct from def)
  )
  select id, rid, hit, coalesce(val, 'false'::jsonb)
    from judged where hit or still
   order by array_position(array['fill', 'update', 'create'], kind), ord, position, id;
$$;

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
  v_stay jsonb; v_linked uuid[]; v_skipped jsonb := '[]';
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
        -- a row its own table calls finished is left alone (A29), unless the rule says otherwise (D23)
        if a.action->'finished' is distinct from 'true'::jsonb and tt.work #> '{finished,options}' ? (tr.cells->>(tt.work #>> '{finished,field_id}')) then
          v_stay := v_stay || jsonb_build_object('k','finished','value',private.erp_row_title(tr.id));
          continue;
        end if;
        v_names := v_names || jsonb_build_array(private.erp_row_title(tr.id));
        v_notes := v_input->'notes';
        v_jobs := v_jobs || jsonb_build_object('op','update','rule',a.id,'version',a.version,'source',r.id,'target',tt.id,
          'row',tr.id,'cells',v_cells,'notes',v_notes);
      end loop;
      v_notes := v_notes || v_stay;
      -- nothing is asked, so the save's answer says which rows stayed (D24)
      if v_names = '[]'::jsonb and v_stay <> '[]'::jsonb then
        v_skipped := v_skipped || jsonb_build_object('target',private.erp_auto_named(tt.name_fa,tt.name_en),
          'names',(select jsonb_agg(x->'value') from jsonb_array_elements(v_stay) x));
      end if;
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
    if private.erp_auto_moment(a.trigger->'values') then v_opt := null;
    elsif tf.type = 'checkbox' then v_opt := ev.trigger_value;
    else
      select private.erp_auto_named(o->>'name_fa',o->>'name_en') into v_opt
        from jsonb_array_elements(tf.config->'options') o where o->'id' = ev.trigger_value;
    end if;
    v_public := v_public || jsonb_build_object(
      'op',a.kind,'rule',private.erp_auto_named(a.name_fa,a.name_en),'why',case when ev.reached then 'reached' else 'names' end,
      'source',jsonb_build_object('table',private.erp_auto_named(st.name_fa,st.name_en),
        'auto_no',r.auto_no,'title',private.erp_row_title(r.id)),
      'trigger',jsonb_build_object('field',private.erp_auto_named(tf.name_fa,tf.name_en),'value',v_opt)
        || case when private.erp_auto_moment(a.trigger->'values') then jsonb_build_object('on',a.trigger->'values') else '{}'::jsonb end,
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
      || case when v_updated <> '[]'::jsonb then jsonb_build_object('updated',v_updated) else '{}'::jsonb end
      || case when v_skipped <> '[]'::jsonb then jsonb_build_object('skipped',v_skipped) else '{}'::jsonb end;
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

-- ================================================================ grants
revoke all on function private.erp_auto_moment(jsonb) from public, anon, authenticated;
revoke all on function private.erp_auto_blank(jsonb) from public, anon, authenticated;
revoke all on function private.erp_auto_value(public.erp_fields, public.erp_rows) from public, anon, authenticated;
revoke all on function private.erp_auto_writes(public.erp_automations) from public, anon, authenticated;
