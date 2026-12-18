-- ERP automations (FR-105) Task 3a: rules, their checks and guards (spec §5.1, §5.2, §5.5; A17, A18).
-- Adds erp_automations, the FK from erp_automation_runs, erp_rows / erp_changes .automation_id, the check
-- private.erp_automation_check, the three builder functions and the guards on fields, tables and modules.
-- Nothing runs a rule yet (Task 3b).

-- ================================================================ tables and columns
create table public.erp_automations (
  id uuid primary key,
  company_id uuid not null references public.companies (id),
  table_id uuid not null references public.erp_tables (id),
  kind text not null,
  name_fa text,
  name_en text not null,
  trigger jsonb not null,
  action jsonb not null,
  ask boolean not null default true,
  active boolean not null default true,
  version integer not null default 1,
  position integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  constraint erp_automations_kind_check check (kind = any (array['create', 'fill'])),
  constraint erp_automations_name_en_check check (char_length(name_en) between 1 and 80),
  constraint erp_automations_name_fa_check check (char_length(name_fa) between 1 and 80),
  constraint erp_automations_shape_check check (jsonb_typeof(trigger) = 'object' and jsonb_typeof(action) = 'object'));
create index erp_automations_table_idx on public.erp_automations (company_id, table_id);
alter table public.erp_automations enable row level security;
revoke all on public.erp_automations from public, anon, authenticated;

alter table public.erp_automation_runs
  add constraint erp_automation_runs_automation_fk foreign key (automation_id) references public.erp_automations (id);
alter table public.erp_rows add column automation_id uuid references public.erp_automations (id);
alter table public.erp_changes add column automation_id uuid references public.erp_automations (id);
alter table public.erp_changes drop constraint erp_changes_entity_check;
alter table public.erp_changes add constraint erp_changes_entity_check check (entity = any (array['module', 'table',
  'field', 'row', 'currency', 'access', 'form', 'automation']));

-- ================================================================ small helpers (Task 3b reuses them)
-- a problem as the check reports it: {reason, field_id?, names?}
create function private.erp_auto_p(p_reason text, p_field uuid default null, p_names text[] default null) returns jsonb
language sql immutable set search_path to '' as $$
  select jsonb_strip_nulls(jsonb_build_object('reason', p_reason, 'field_id', p_field, 'names', to_jsonb(p_names)));
$$;

-- a uuid out of a jsonb string; null when absent; bad_value when malformed
create function private.erp_auto_uuid(p jsonb) returns uuid
language plpgsql stable security definer set search_path to '' as $$
begin
  if p is null or jsonb_typeof(p) = 'null' then return null; end if;
  if jsonb_typeof(p) <> 'string' or lower(p #>> '{}') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    perform private.erp_invalid('bad_value'); end if;
  return lower(p #>> '{}')::uuid;
end; $$;

-- the other end of a link pair (the field on the other table); null when p_link is not a link
create function private.erp_auto_link_back(p_link uuid) returns uuid
language sql stable security definer set search_path to '' as $$
  select (f.config ->> 'reverse_field_id')::uuid from public.erp_fields f where f.id = p_link and f.type = 'link';
$$;

-- may a rule write into this field? (active, and not computed / automatic / a name list)
create function private.erp_auto_writable(p public.erp_fields) returns boolean
language sql immutable set search_path to '' as $$
  select p.active and p.type <> all (array['auto_number', 'lookup', 'rollup', 'formula', 'names',
    'created_at', 'created_by', 'updated_at', 'updated_by']);
$$;

-- does a copy of p_src fit into p_target? (§5.2: same type; any text type or auto-number into text / long text;
-- links to the same table; several people / rows never into a single field)
create function private.erp_auto_copies(p_target public.erp_fields, p_src public.erp_fields) returns boolean
language plpgsql stable security definer set search_path to '' as $$
begin
  if not p_src.active or p_src.id = p_target.id or not private.erp_auto_writable(p_target)
     or p_src.type = any (array['lookup', 'rollup', 'formula', 'names', 'created_at', 'created_by', 'updated_at', 'updated_by']) then
    return false; end if;
  if p_target.type in ('text', 'long_text') then
    if p_src.type <> all (array['text', 'long_text', 'email', 'url', 'phone', 'auto_number']) then return false; end if;
  elsif p_src.type <> p_target.type then
    return false;
  end if;
  if p_target.type = 'link' then
    if p_src.config ->> 'target_table_id' is null or p_src.config ->> 'target_table_id' is distinct from p_target.config ->> 'target_table_id' then
      return false; end if;
  end if;
  if p_src.type in ('person', 'link') and coalesce((p_src.config ->> 'multiple')::boolean, false)
     and not (p_target.type in ('person', 'link') and coalesce((p_target.config ->> 'multiple')::boolean, false)) then
    return false; end if;
  return true;
end; $$;

-- would this fill (one entry of action.fills) write into a field the trigger watches? A copy always does; a fixed value
-- only when it is one of the trigger's values.
create function private.erp_auto_hits(p_fill jsonb, p_trigger jsonb) returns boolean
language sql immutable set search_path to '' as $$
  select exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_fill -> 'from') = 'array' then p_fill -> 'from' else '[]'::jsonb end) s
                  where s ->> 't' = 'field'
                     or (s ->> 't' = 'fixed'
                         and ((jsonb_typeof(s -> 'value') = 'string' and jsonb_typeof(p_trigger -> 'values') = 'array'
                               and p_trigger -> 'values' ? (s ->> 'value'))
                              or (jsonb_typeof(p_trigger -> 'values') = 'boolean' and p_trigger -> 'values' = s -> 'value'))));
$$;

-- "<source table> › <rule>" as the in_use lists show it
create function private.erp_automation_label(p_id uuid) returns text
language sql stable security definer set search_path to '' as $$
  select coalesce(t.name_fa, t.name_en) || ' › ' || coalesce(a.name_fa, a.name_en)
    from public.erp_automations a join public.erp_tables t on t.id = a.table_id where a.id = p_id;
$$;

-- every field a rule reads or writes: trigger, name list, both ends of its link, fill targets and copied sources
create function private.erp_automation_fields(p_id uuid) returns uuid[]
language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(distinct x.fid), '{}'::uuid[]) from (
    select (a.trigger ->> 'field_id')::uuid as fid from public.erp_automations a where a.id = p_id
    union all select (a.action ->> 'names_field_id')::uuid from public.erp_automations a where a.id = p_id
    union all select (a.action ->> 'link_field_id')::uuid from public.erp_automations a where a.id = p_id
    union all select private.erp_auto_link_back((a.action ->> 'link_field_id')::uuid) from public.erp_automations a where a.id = p_id
    union all select (fl ->> 'field_id')::uuid
      from public.erp_automations a, jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) fl
     where a.id = p_id
    -- the other end of a link a fill writes into (a copied link needs it to allow several rows with a name list)
    union all select private.erp_auto_link_back((fl ->> 'field_id')::uuid)
      from public.erp_automations a, jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) fl
     where a.id = p_id
    union all select (s ->> 'field_id')::uuid
      from public.erp_automations a, jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) fl,
           jsonb_array_elements(case when jsonb_typeof(fl -> 'from') = 'array' then fl -> 'from' else '[]'::jsonb end) s
     where a.id = p_id and s ->> 't' = 'field') x
   where x.fid is not null;
$$;

-- the active rules of the caller's company that use any of these fields (null when none)
create function private.erp_automation_users(p_fields uuid[]) returns uuid[]
language sql stable security definer set search_path to '' as $$
  select array_agg(a.id order by a.id) from public.erp_automations a
   where a.company_id = private.erp_company() and a.active and private.erp_automation_fields(a.id) && p_fields;
$$;

-- ================================================================ the shape of a rule
-- Cleans what the client sent: {trigger, action}. Malformed -> bad_value. Meaning is judged by the check.
create function private.erp_automation_shape(p_kind text, p_trigger jsonb, p_action jsonb) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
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
  if p_kind = 'create' then
    if private.erp_auto_uuid(p_action -> 'target_table_id') is not null then
      v_act := v_act || jsonb_build_object('target_table_id', private.erp_auto_uuid(p_action -> 'target_table_id')); end if;
    if private.erp_auto_uuid(p_action -> 'link_field_id') is not null then
      v_act := v_act || jsonb_build_object('link_field_id', private.erp_auto_uuid(p_action -> 'link_field_id')); end if;
    if private.erp_auto_uuid(p_action -> 'names_field_id') is not null then
      v_act := v_act || jsonb_build_object('names_field_id', private.erp_auto_uuid(p_action -> 'names_field_id')); end if;
  end if;
  if p_action ? 'fills' and jsonb_typeof(p_action -> 'fills') <> 'null' then
    if jsonb_typeof(p_action -> 'fills') <> 'array' or jsonb_array_length(p_action -> 'fills') > 50 then
      perform private.erp_invalid('bad_value'); end if;
    for fl in select x from jsonb_array_elements(p_action -> 'fills') x loop
      if jsonb_typeof(fl) <> 'object' or jsonb_typeof(fl -> 'from') is distinct from 'array'
         or jsonb_array_length(fl -> 'from') > 50 then perform private.erp_invalid('bad_value'); end if;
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
      v_fills := v_fills || jsonb_build_array(jsonb_build_object('field_id', private.erp_auto_uuid(fl -> 'field_id'), 'from', v_from));
    end loop;
  end if;
  v_act := v_act || jsonb_build_object('fills', v_fills);
  return jsonb_build_object('trigger', jsonb_build_object('field_id', private.erp_auto_uuid(p_trigger -> 'field_id'), 'values', v_vals),
                            'action', v_act);
end; $$;

-- ================================================================ the check
-- The first problem of a stored rule against the fields as they are now, as {reason, field_id?, names?}; null when sound.
-- p_chain = false leaves out A17 / A18 (an inactive rule is saved without them).
create function private.erp_automation_problem(p_id uuid, p_chain boolean default true) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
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
  if a.kind = 'create' then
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

  -- ---- fills
  for fl in select x from jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) x loop
    v_fid := nullif(fl ->> 'field_id', '')::uuid;
    if a.kind = 'create' and v_fid = lf.id then return private.erp_auto_p('rule_link', lf.id); end if;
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
        if tgt.type = 'link' and v_has_names then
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

-- the raising form
create function private.erp_automation_check(p_id uuid, p_chain boolean default true) returns void
language plpgsql stable security definer set search_path to '' as $$
declare v_p jsonb := private.erp_automation_problem(p_id, p_chain);
begin
  if v_p is null then return; end if;
  perform private.erp_invalid(v_p ->> 'reason', nullif(v_p ->> 'field_id', '')::uuid, null,
    (select array_agg(x) from jsonb_array_elements_text(coalesce(v_p -> 'names', '[]'::jsonb)) x));
end; $$;

-- ================================================================ reading a rule
create function private.erp_automation_json(p_id uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  with a as (select * from public.erp_automations where id = p_id),
  pp as (
    select distinct pr.id, pr.full_name, pr.active
      from a cross join lateral jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) fl
      cross join lateral jsonb_array_elements(case when jsonb_typeof(fl -> 'from') = 'array' then fl -> 'from' else '[]'::jsonb end) s
      cross join lateral jsonb_array_elements_text(case when s ->> 't' <> 'fixed' then '[]'::jsonb
                                     when jsonb_typeof(s -> 'value') = 'array' then s -> 'value'
                                     when jsonb_typeof(s -> 'value') = 'string' then jsonb_build_array(s -> 'value')
                                     else '[]'::jsonb end) v(pid)
      join public.erp_fields tf on tf.id::text = fl ->> 'field_id' and tf.type = 'person'
      join public.profiles pr on pr.id::text = v.pid and pr.company_id = a.company_id)
  select jsonb_build_object('id', a.id, 'table_id', a.table_id, 'kind', a.kind, 'name_fa', a.name_fa, 'name_en', a.name_en,
    'trigger', a.trigger, 'action', a.action, 'ask', a.ask, 'active', a.active, 'version', a.version, 'position', a.position,
    'warnings', case when exists (select 1 from pp where not pp.active)
                     then jsonb_build_array(jsonb_build_object('k', 'inactive_person',
                            'names', (select jsonb_agg(pp.full_name order by pp.full_name collate "C", pp.id) from pp where not pp.active)))
                     else '[]'::jsonb end,
    'people', coalesce((select jsonb_object_agg(pp.id::text, jsonb_build_object('id', pp.id, 'full_name', pp.full_name, 'active', pp.active)) from pp),
                       '{}'::jsonb))
    from a;
$$;

-- ================================================================ builder functions
create function public.app_erp_automations(p_table uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_co uuid := private.erp_company();
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  perform 1 from public.erp_tables t where t.id = p_table and t.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  return coalesce((select jsonb_agg(private.erp_automation_json(a.id) order by a.position, a.created_at, a.id)
                     from public.erp_automations a where a.table_id = p_table and a.company_id = v_co), '[]'::jsonb);
end; $$;

create function public.app_erp_save_automation(p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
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
    if v_kind is null or v_kind not in ('create', 'fill') then perform private.erp_invalid('bad_value'); end if;
    v_in_act := case when p ? 'action' then p -> 'action' else v_old.action end;
    v_tt := case when v_kind = 'create' and jsonb_typeof(v_in_act) = 'object' then private.erp_auto_uuid(v_in_act -> 'target_table_id') end;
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
    v_ask := case when p ? 'ask' then (p ->> 'ask')::boolean when v_exists then v_old.ask else true end;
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

create function public.app_erp_retire_automation(p_id uuid, p_active boolean) returns void
language plpgsql security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_a public.erp_automations; v_tt uuid; v_tbl public.erp_tables; v_oldj jsonb; v_ver int;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p_active is null then perform private.erp_invalid('bad_value'); end if;
  select * into v_a from public.erp_automations where id = p_id;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_a.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_tt := case when v_a.kind = 'create' then nullif(v_a.action ->> 'target_table_id', '')::uuid end;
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

-- ================================================================ grants
revoke all on function private.erp_auto_p(text, uuid, text[]) from public, anon, authenticated;
revoke all on function private.erp_auto_uuid(jsonb) from public, anon, authenticated;
revoke all on function private.erp_auto_link_back(uuid) from public, anon, authenticated;
revoke all on function private.erp_auto_writable(public.erp_fields) from public, anon, authenticated;
revoke all on function private.erp_auto_copies(public.erp_fields, public.erp_fields) from public, anon, authenticated;
revoke all on function private.erp_auto_hits(jsonb, jsonb) from public, anon, authenticated;
revoke all on function private.erp_automation_label(uuid) from public, anon, authenticated;
revoke all on function private.erp_automation_fields(uuid) from public, anon, authenticated;
revoke all on function private.erp_automation_users(uuid[]) from public, anon, authenticated;
revoke all on function private.erp_automation_shape(text, jsonb, jsonb) from public, anon, authenticated;
revoke all on function private.erp_automation_problem(uuid, boolean) from public, anon, authenticated;
revoke all on function private.erp_automation_check(uuid, boolean) from public, anon, authenticated;
revoke all on function private.erp_automation_json(uuid) from public, anon, authenticated;
revoke all on function public.app_erp_automations(uuid) from public, anon;
revoke all on function public.app_erp_save_automation(jsonb) from public, anon;
revoke all on function public.app_erp_retire_automation(uuid, boolean) from public, anon;
grant execute on function public.app_erp_automations(uuid) to authenticated;
grant execute on function public.app_erp_save_automation(jsonb) to authenticated;
grant execute on function public.app_erp_retire_automation(uuid, boolean) to authenticated;

-- ================================================================ guards on existing functions (bodies from schema.sql)

CREATE OR REPLACE FUNCTION private.erp_field_users(p_ids uuid[]) RETURNS text[]
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  with ids as (select coalesce(array_agg(v.fid::text), '{}'::text[]) as a from unnest(p_ids) as v(fid)),
  hits as (
    select coalesce(t.name_fa, t.name_en) || ' › ' || coalesce(f.name_fa, f.name_en) as nm, f.id
      from public.erp_fields f join public.erp_tables t on t.id = f.table_id, ids
     where f.company_id = private.erp_company() and f.active
       and ((f.type in ('lookup', 'rollup')
             and (f.config->>'link_field_id' = any(ids.a) or f.config->>'target_field_id' = any(ids.a)
                  or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                                     then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                              where c->>'field' = any(ids.a))))
            or (f.type = 'formula' and jsonb_typeof(f.config->'reads') = 'array' and f.config->'reads' ?| ids.a)
            or (f.type = 'city' and f.config->>'province_field_id' = any(ids.a))))
  select array_agg(h.nm order by h.nm collate "C", h.id) from (
    select hits.nm, hits.id from hits
    union all
    -- active automations that read or write one of these fields: "<table> › <rule>"
    select private.erp_automation_label(r.rid), r.rid from unnest(private.erp_automation_users(p_ids)) as r(rid)) h;
$$;


CREATE OR REPLACE FUNCTION public.app_erp_retire_table(p_id uuid, p_retired boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_t public.erp_tables; v_oldj jsonb; v_names text[];
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_t from public.erp_tables where id = p_id and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if (v_t.retired_at is not null) = coalesce(p_retired, false) then return; end if;
  -- an active rule of a table that stays live creates rows here (read after this table is locked)
  if coalesce(p_retired, false) then
    select array_agg(private.erp_automation_label(a.id) order by private.erp_automation_label(a.id) collate "C", a.id) into v_names
      from public.erp_automations a
     where a.company_id = v_co and a.active and a.kind = 'create' and a.action ->> 'target_table_id' = p_id::text
       and a.table_id <> p_id
       and exists (select 1 from public.erp_tables st join public.erp_modules sm on sm.id = st.module_id
                    where st.id = a.table_id and st.retired_at is null and sm.retired_at is null);
    if v_names is not null then perform private.erp_invalid('in_use', null, array_length(v_names, 1), v_names); end if;
  end if;
  v_oldj := private.erp_table_json(p_id);
  update public.erp_tables set retired_at = case when p_retired then now() end, updated_at = now(),
    updated_by = auth.uid() where id = p_id;
  perform private.erp_log('table', p_id, p_id, null, null, case when p_retired then 'retire' else 'restore' end,
    null, v_oldj, private.erp_table_json(p_id), null);
end; $$;


CREATE OR REPLACE FUNCTION public.app_erp_retire_module(p_id uuid, p_retired boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_m public.erp_modules; v_oldj jsonb; v_names text[];
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_m from public.erp_modules where id = p_id and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if (v_m.retired_at is not null) = coalesce(p_retired, false) then return; end if;
  -- an active rule of a table that stays live (another module, not retired) creates rows in a table of this module
  if coalesce(p_retired, false) then
    select array_agg(private.erp_automation_label(a.id) order by private.erp_automation_label(a.id) collate "C", a.id) into v_names
      from public.erp_automations a
     where a.company_id = v_co and a.active and a.kind = 'create'
       and exists (select 1 from public.erp_tables tt where tt.id::text = a.action ->> 'target_table_id' and tt.module_id = p_id)
       and exists (select 1 from public.erp_tables st join public.erp_modules sm on sm.id = st.module_id
                    where st.id = a.table_id and st.module_id <> p_id and st.retired_at is null and sm.retired_at is null);
    if v_names is not null then perform private.erp_invalid('in_use', null, array_length(v_names, 1), v_names); end if;
  end if;
  v_oldj := private.erp_module_json(p_id);
  update public.erp_modules set retired_at = case when p_retired then now() end, updated_at = now(),
    updated_by = auth.uid() where id = p_id;
  perform private.erp_log('module', p_id, null, null, null, case when p_retired then 'retire' else 'restore' end,
    null, v_oldj, private.erp_module_json(p_id), null);
end; $$;


CREATE OR REPLACE FUNCTION public.app_erp_save_field(p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_table uuid; v_tbl public.erp_tables; v_id uuid;
  v_old public.erp_fields; v_exists boolean; v_type text; v_fa text; v_en text; v_cfg jsonb; v_active boolean;
  v_kfa text; v_ken text; v_ver int; v_back bigint; v_oldj jsonb; v_new jsonb;
  v_peek public.erp_fields; v_other uuid; v_tgt public.erp_tables; v_rid uuid; v_rfa text; v_ren text; v_i int;
  v_rver int; v_n int; v_mult jsonb; v_lid text; v_rnew jsonb;
  v_to_multi boolean; v_row record; v_cellnew jsonb;
  v_gr uuid[] := '{}'; v_gp jsonb; v_gn text[]; v_gi uuid;
  v_has_next boolean := false; v_nn numeric; v_nmax bigint; v_oldnext bigint; v_start numeric := 1; v_nw jsonb; v_ow jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_table := nullif(p->>'table_id', '')::uuid;
    perform 1 from public.erp_tables where id = v_table and company_id = v_co;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
    -- peek (no lock yet) to learn which tables to lock
    select * into v_peek from public.erp_fields where id = v_id;
    if found and (v_peek.company_id <> v_co or v_peek.table_id <> v_table) then
      raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_type := case when v_peek.id is not null then v_peek.type else p->>'type' end;
    v_other := null;
    if v_type = 'link' then
      if v_peek.id is not null then v_other := (v_peek.config->>'target_table_id')::uuid;
      elsif jsonb_typeof(p->'config') = 'object' then v_other := nullif(p->'config'->>'target_table_id', '')::uuid; end if;
      perform private.erp_lock_tables(array[v_table, v_other], null);
    elsif v_type in ('lookup', 'rollup') then
      v_lid := coalesce(case when jsonb_typeof(p->'config') = 'object' then nullif(p->'config'->>'link_field_id', '') end,
                        v_peek.config->>'link_field_id');
      if v_lid is not null then
        select (l.config->>'target_table_id')::uuid into v_other from public.erp_fields l
         where l.id = v_lid::uuid and l.table_id = v_table and l.type = 'link';
      end if;
      perform private.erp_lock_tables(array[v_table], array[v_other]);
    else
      perform private.erp_lock_tables(array[v_table], null);
    end if;
    select * into v_tbl from public.erp_tables where id = v_table and company_id = v_co;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if v_tbl.retired_at is not null then perform private.erp_invalid('retired'); end if;
    select * into v_old from public.erp_fields where id = v_id;
    v_exists := found;
    if v_exists and (v_old.company_id <> v_co or v_old.table_id <> v_table) then
      raise exception 'erp: forbidden' using errcode = '42501'; end if;
    if v_exists then
      v_type := v_old.type;
      if nullif(p->>'type', '') is not null and p->>'type' <> v_old.type then
        perform private.erp_invalid('use_change_type', v_id); end if;
    else
      v_type := p->>'type';
      if v_type in ('created_at', 'created_by', 'updated_at', 'updated_by') then
        perform private.erp_invalid('automatic_column', v_id); end if;
      if v_type is null or v_type not in ('text','long_text','number','money','currency','date','single_select',
          'multi_select','checkbox','person','auto_number','link','lookup','rollup','formula',
          'email','url','phone','percent','duration','rating','province','city','names') then
        perform private.erp_invalid('bad_value'); end if;
    end if;
    v_fa := case when p ? 'name_fa' then nullif(btrim(coalesce(p->>'name_fa', '')), '') else v_old.name_fa end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    if v_en is null then perform private.erp_invalid('name_required', v_id); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80 then perform private.erp_invalid('too_long', v_id); end if;
    v_active := case when v_exists then v_old.active else true end;
    if v_active then
      v_kfa := nullif(private.erp_name_key(v_fa), ''); v_ken := nullif(private.erp_name_key(v_en), '');
      if exists (select 1 from public.erp_fields f
                  where f.table_id = v_table and f.active and f.id <> v_id
                    and (private.erp_name_key(f.name_fa) in (v_kfa, v_ken)
                         or private.erp_name_key(f.name_en) in (v_kfa, v_ken))) then
        perform private.erp_invalid('name_taken', v_id); end if;
    end if;
    if p ? 'config' and jsonb_typeof(p->'config') not in ('object', 'null') then
      perform private.erp_invalid('bad_value', v_id); end if;

    -- ---- create a link pair: owner field here, reverse field in the target table
    if v_type = 'link' and not v_exists then
      if v_other is null or jsonb_typeof(p->'config') is distinct from 'object' then
        perform private.erp_invalid('bad_value', v_id); end if;
      select * into v_tgt from public.erp_tables where id = v_other and company_id = v_co;
      if not found or v_other = v_table or v_tgt.retired_at is not null
         or exists (select 1 from public.erp_modules m where m.id = v_tgt.module_id and m.retired_at is not null)
        then perform private.erp_invalid('link_target', v_id); end if;
      v_mult := p->'config'->'multiple';
      if v_mult is not null and jsonb_typeof(v_mult) <> 'null' and jsonb_typeof(v_mult) <> 'boolean' then
        perform private.erp_invalid('bad_value', v_id); end if;
      v_mult := to_jsonb(coalesce(case when jsonb_typeof(v_mult) = 'boolean' then (v_mult #>> '{}')::boolean end, false));
      if (select count(*) from public.erp_fields where table_id = v_table
            and type not in ('created_at','created_by','updated_at','updated_by')) >= 200
         or (select count(*) from public.erp_fields where table_id = v_other
               and type not in ('created_at','created_by','updated_at','updated_by')) >= 200 then
        perform private.erp_invalid('too_many_fields', v_id); end if;
      v_rid := coalesce(nullif(p->>'reverse_id', '')::uuid, gen_random_uuid());
      v_rfa := v_tbl.name_fa; v_ren := v_tbl.name_en; v_i := 1;
      loop
        exit when not exists (select 1 from public.erp_fields f
                               where f.table_id = v_other and f.active
                                 and (private.erp_name_key(f.name_fa) in (nullif(private.erp_name_key(v_rfa), ''), nullif(private.erp_name_key(v_ren), ''))
                                      or private.erp_name_key(f.name_en) in (nullif(private.erp_name_key(v_rfa), ''), nullif(private.erp_name_key(v_ren), ''))));
        v_i := v_i + 1;
        v_rfa := case when v_tbl.name_fa is null then null
                      else left(v_tbl.name_fa, 80 - char_length(' ' || v_i)) || ' ' || v_i end;
        v_ren := left(v_tbl.name_en, 80 - char_length(' ' || v_i)) || ' ' || v_i;
      end loop;
      insert into public.erp_fields(id, company_id, table_id, type, name_fa, name_en, config, position, created_by, updated_by)
        values (v_id, v_co, v_table, 'link', v_fa, v_en,
          jsonb_build_object('target_table_id', v_other, 'reverse_field_id', v_rid, 'multiple', v_mult, 'owner', true),
          (select coalesce(max(position), -1) + 1 from public.erp_fields where table_id = v_table), auth.uid(), auth.uid());
      insert into public.erp_fields(id, company_id, table_id, type, name_fa, name_en, config, position, created_by, updated_by)
        values (v_rid, v_co, v_other, 'link', v_rfa, v_ren,
          jsonb_build_object('target_table_id', v_table, 'reverse_field_id', v_id, 'multiple', true, 'owner', false),
          (select coalesce(max(position), -1) + 1 from public.erp_fields where table_id = v_other), auth.uid(), auth.uid());
      update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
        where id = v_table returning schema_version into v_ver;
      update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
        where id = v_other returning schema_version into v_rver;
      v_new := private.erp_field_json(v_id);
      v_rnew := private.erp_field_json(v_rid);
      perform private.erp_log('field', v_id, v_table, null, v_id, 'create', v_ver, null, v_new, v_op);
      perform private.erp_log('field', v_rid, v_other, null, v_rid, 'create', v_rver, null, v_rnew, v_op);
      perform private.erp_op_put(v_op, 'save_field', v_new);
      return v_new;
    end if;

    -- the first Province / City field of a company whose city list was never seeded seeds it (as Sales does)
    if not v_exists and v_type in ('province', 'city') then perform private.erp_places_seed(v_co); end if;
    v_cfg := private.erp_field_config(v_type, case when jsonb_typeof(p->'config') = 'object' then p->'config' end,
      case when v_exists then v_old.config end, v_table, v_id);
    -- automations (FR-105): the active rules using this field that are sound now; checked again after the write
    if v_exists and v_cfg is distinct from v_old.config then
      select coalesce(array_agg(r.rid), '{}') into v_gr
        from unnest(coalesce(private.erp_automation_users(array[v_id]), '{}'::uuid[])) as r(rid)
       where private.erp_automation_problem(r.rid, true) is null;
    end if;
    -- ---- Next number (existing auto_number only) / Start number (on create); neither is stored in config
    v_has_next := coalesce(jsonb_typeof(p->'config') = 'object' and p->'config' ? 'next_number', false);
    if v_has_next then
      if not v_exists or v_type <> 'auto_number' or jsonb_typeof(p->'config'->'next_number') is distinct from 'number' then
        perform private.erp_invalid('bad_value', v_id); end if;
      v_nn := (p->'config'->>'next_number')::numeric;
      if v_nn <> trunc(v_nn) or v_nn < 1 or v_nn > 999999999 then perform private.erp_invalid('bad_value', v_id); end if;
      select coalesce(max(r.auto_no), 0) into v_nmax from public.erp_rows r where r.table_id = v_table;
      if v_nn <= v_nmax then
        raise exception 'erp: invalid input' using errcode = '22023', detail = jsonb_strip_nulls(jsonb_build_object(
          'reason', 'next_number_low', 'field_id', v_id, 'max', v_nmax))::text;
      end if;
      v_oldnext := v_tbl.auto_seq + 1;
      update public.erp_tables set auto_seq = v_nn - 1 where id = v_table;
    end if;
    if v_type = 'auto_number' and not v_exists and jsonb_typeof(p->'config') = 'object' and p->'config' ? 'start_number'
       and jsonb_typeof(p->'config'->'start_number') <> 'null' then
      if jsonb_typeof(p->'config'->'start_number') <> 'number' then perform private.erp_invalid('bad_value', v_id); end if;
      v_start := (p->'config'->>'start_number')::numeric;
      if v_start <> trunc(v_start) or v_start < 1 or v_start > 999999999 then perform private.erp_invalid('bad_value', v_id); end if;
    end if;
    -- ---- edit a link: switching "several rows" off needs every cell on this side to hold at most one
    if v_type = 'link' and v_exists and v_old.config->>'multiple' = 'true' and v_cfg->>'multiple' = 'false' then
      if v_old.config->>'owner' = 'true' then
        select count(*) into v_n from (select 1 from public.erp_links l
          where l.field_id = v_id and l.deleted_at is null group by l.from_row having count(*) > 1) g;
      else
        select count(*) into v_n from (select 1 from public.erp_links l
          where l.field_id = (v_old.config->>'reverse_field_id')::uuid and l.deleted_at is null
          group by l.to_row having count(*) > 1) g;
      end if;
      if v_n > 0 then perform private.erp_invalid('link_single', v_id, v_n); end if;
    end if;
    -- ---- edit a person field: switching "several people" rewrites every cell (string <-> one-item array)
    if v_type = 'person' and v_exists
       and coalesce(v_old.config->>'multiple', 'false') is distinct from coalesce(v_cfg->>'multiple', 'false') then
      v_to_multi := v_cfg->>'multiple' = 'true';
      perform 1 from (select x.id from public.erp_rows x
                       where x.table_id = v_table and x.deleted_at is null and x.cells ? v_id::text
                       order by x.id for update) l;
      if not v_to_multi then
        select count(*) into v_n from public.erp_rows x
         where x.table_id = v_table and x.deleted_at is null and jsonb_typeof(x.cells -> v_id::text) = 'array'
           and jsonb_array_length(x.cells -> v_id::text) > 1;
        if v_n > 0 then perform private.erp_invalid('person_single', v_id, v_n); end if;
        if exists (select 1 from public.erp_fields f
                    where f.company_id = v_co and f.active and f.type = 'rollup'
                      and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                                          then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                                   where c->>'field' = v_id::text and c->>'op' = 'all_of')) then
          perform private.erp_invalid('in_use', v_id, null, (
            select array_agg(coalesce(t.name_fa, t.name_en) || ' › ' || coalesce(f.name_fa, f.name_en) order by coalesce(t.name_fa, t.name_en) collate "C", f.id)
              from public.erp_fields f join public.erp_tables t on t.id = f.table_id
             where f.company_id = v_co and f.active and f.type = 'rollup'
               and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                                   then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                            where c->>'field' = v_id::text and c->>'op' = 'all_of')));
        end if;
      end if;
      for v_row in select x.id, x.cells -> v_id::text as cell, x.version from public.erp_rows x
                    where x.table_id = v_table and x.deleted_at is null
                      and jsonb_typeof(x.cells -> v_id::text) = (case when v_to_multi then 'string' else 'array' end)
                    order by x.created_at, x.id loop
        v_cellnew := case when v_to_multi then jsonb_build_array(v_row.cell) else v_row.cell -> 0 end;
        update public.erp_rows set cells = jsonb_set(cells, array[v_id::text], v_cellnew), version = version + 1
          where id = v_row.id;
        perform private.erp_log('row', v_row.id, v_table, v_row.id, v_id, 'update', v_row.version + 1,
          v_row.cell, v_cellnew, v_op);
      end loop;
    end if;
    if not v_exists then
      if (select count(*) from public.erp_fields where table_id = v_table
            and type not in ('created_at','created_by','updated_at','updated_by')) >= 200 then
        perform private.erp_invalid('too_many_fields', v_id); end if;
      if v_type = 'auto_number' and exists (select 1 from public.erp_fields where table_id = v_table
                                              and type = 'auto_number') then
        perform private.erp_invalid('auto_exists', v_id); end if;
      insert into public.erp_fields(id, company_id, table_id, type, name_fa, name_en, config, position, created_by, updated_by)
        values (v_id, v_co, v_table, v_type, v_fa, v_en, v_cfg,
          (select coalesce(max(position), -1) + 1 from public.erp_fields where table_id = v_table),
          auth.uid(), auth.uid());
      if v_type = 'auto_number' then
        with n as (select r.id, row_number() over (order by r.created_at, r.id) rn
                     from public.erp_rows r where r.table_id = v_table)
        update public.erp_rows r set auto_no = v_start - 1 + n.rn from n where r.id = n.id;
        get diagnostics v_back = row_count;
        update public.erp_tables set auto_seq = v_start - 1 + v_back where id = v_table;
      end if;
    else
      v_oldj := private.erp_field_json(v_id);
      update public.erp_fields set name_fa = v_fa, name_en = v_en, config = v_cfg, updated_at = now(),
        updated_by = auth.uid() where id = v_id;
    end if;
    update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
      where id = v_table returning schema_version into v_ver;
    if coalesce(array_length(v_gr, 1), 0) > 0 then
      for v_gi in select g.x from unnest(v_gr) as g(x) order by g.x loop
        v_gp := private.erp_automation_problem(v_gi, true);
        if v_gp is not null and v_gp ->> 'reason' = 'rule_default' then
          perform private.erp_invalid('rule_default', nullif(v_gp ->> 'field_id', '')::uuid, null,
            array[private.erp_automation_label(v_gi)]);
        end if;
      end loop;
      select array_agg(private.erp_automation_label(g.x) order by private.erp_automation_label(g.x) collate "C", g.x) into v_gn
        from unnest(v_gr) as g(x) where private.erp_automation_problem(g.x, true) is not null;
      if v_gn is not null then perform private.erp_invalid('in_use', v_id, array_length(v_gn, 1), v_gn); end if;
    end if;
    v_new := private.erp_field_json(v_id);
    v_nw := v_new || case when v_back is not null then jsonb_build_object('backfilled', v_back) else '{}'::jsonb end
                  || case when v_has_next then jsonb_build_object('next_number', v_nn) else '{}'::jsonb end;
    v_ow := case when v_has_next then v_oldj || jsonb_build_object('next_number', v_oldnext) else v_oldj end;
    perform private.erp_log('field', v_id, v_table, null, v_id, case when v_exists then 'update' else 'create' end, v_ver,
      v_ow, v_nw, v_op);
    perform private.erp_op_put(v_op, 'save_field', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

