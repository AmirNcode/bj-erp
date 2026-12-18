-- ERP automations (FR-105) Task 2: the Name list field type (spec §4, A6).
-- `names` cells are arrays of {id, text}; a name that created rows (erp_automation_runs) is locked.
-- erp_automation_runs is created here because the lock needs it; Task 3b fills it and Task 3a adds its automation FK.

alter table public.erp_fields drop constraint erp_fields_type_check;
alter table public.erp_fields add constraint erp_fields_type_check check (type = any (array['text', 'long_text', 'number',
  'money', 'currency', 'date', 'single_select', 'multi_select', 'checkbox', 'person', 'auto_number', 'link', 'lookup',
  'rollup', 'formula', 'email', 'url', 'phone', 'percent', 'duration', 'rating', 'created_at', 'created_by', 'updated_at',
  'updated_by', 'province', 'city', 'names']));

create table public.erp_automation_runs (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies (id),
  automation_id uuid not null,
  source_row uuid not null references public.erp_rows (id),
  names_field_id uuid references public.erp_fields (id),
  name_id uuid,
  target_table_id uuid not null references public.erp_tables (id),
  created_row uuid not null references public.erp_rows (id),
  at timestamptz not null default now(),
  actor uuid);
-- with a name list: one run per source row, list, name and target table (A15); without one: per rule and source row
create unique index erp_automation_runs_name_uniq on public.erp_automation_runs
  (source_row, names_field_id, name_id, target_table_id) nulls not distinct where names_field_id is not null;
create unique index erp_automation_runs_rule_uniq on public.erp_automation_runs
  (automation_id, source_row) where names_field_id is null;
create index erp_automation_runs_created_idx on public.erp_automation_runs (created_row);
alter table public.erp_automation_runs enable row level security;
revoke all on public.erp_automation_runs from public, anon, authenticated;

-- ================================================================ the lock (A6)
-- Called by erp_row_save for a changed names cell: a name with a run may not change its text, and may be dropped only
-- when every row it created is deleted.
create function private.erp_names_check(p_row uuid, p_field uuid, p_old jsonb, p_new jsonb) returns void
language plpgsql security definer set search_path to '' as $$
declare o jsonb; v_text text;
begin
  for o in select x from jsonb_array_elements(case when jsonb_typeof(p_old) = 'array' then p_old else '[]'::jsonb end) x loop
    if not exists (select 1 from public.erp_automation_runs ru
                    where ru.source_row = p_row and ru.names_field_id = p_field and ru.name_id::text = o ->> 'id') then
      continue; end if;
    select n ->> 'text' into v_text
      from jsonb_array_elements(case when jsonb_typeof(p_new) = 'array' then p_new else '[]'::jsonb end) n
     where n ->> 'id' = o ->> 'id';
    if v_text is null then
      if exists (select 1 from public.erp_automation_runs ru join public.erp_rows cr on cr.id = ru.created_row
                  where ru.source_row = p_row and ru.names_field_id = p_field and ru.name_id::text = o ->> 'id'
                    and cr.deleted_at is null) then
        perform private.erp_invalid('name_used', p_field, null, array[o ->> 'text']); end if;
    elsif v_text is distinct from o ->> 'text' then
      perform private.erp_invalid('name_used', p_field, null, array[o ->> 'text']);
    end if;
  end loop;
end; $$;
revoke all on function private.erp_names_check(uuid, uuid, jsonb, jsonb) from public, anon, authenticated;

-- ================================================================ computed: NameStatus
-- The old function keeps its body under a new name; the wrapper adds computed[row][namesFieldId] = NameStatus
-- (name id -> the rows it created). Runs without a name (name_id null) are left out; no key when no name has a run.
alter function private.erp_computed(uuid, uuid[]) rename to erp_computed_core;
create function private.erp_computed(p_table uuid, p_rows uuid[]) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_out jsonb := private.erp_computed_core(p_table, p_rows); v_co uuid := private.erp_company(); v_names jsonb;
begin
  if v_co is null or coalesce(array_length(p_rows, 1), 0) = 0 then return v_out; end if;
  if not exists (select 1 from public.erp_fields f where f.table_id = p_table and f.company_id = v_co and f.active and f.type = 'names') then
    return v_out; end if;
  select coalesce(jsonb_object_agg(g.row_id, g.obj), '{}'::jsonb) into v_names
    from (select s.source_row::text as row_id, jsonb_object_agg(s.field_id, s.byname) as obj
            from (select q.source_row, q.names_field_id::text as field_id, jsonb_object_agg(q.name_id::text, q.items) as byname
                    from (select ru.source_row, ru.names_field_id, ru.name_id,
                                 jsonb_agg(jsonb_build_object('row', ru.created_row, 'table_id', ru.target_table_id,
                                                              'deleted', cr.deleted_at is not null)
                                           order by ru.at, ru.created_row) as items
                            from public.erp_automation_runs ru
                            join public.erp_rows cr on cr.id = ru.created_row
                            join public.erp_fields nf on nf.id = ru.names_field_id and nf.active and nf.table_id = p_table
                           where ru.company_id = v_co and ru.source_row = any(p_rows) and ru.name_id is not null
                           group by ru.source_row, ru.names_field_id, ru.name_id) q
                   group by q.source_row, q.names_field_id) s
           group by s.source_row) g;
  select v_out || coalesce(jsonb_object_agg(e.key, coalesce(v_out -> e.key, '{}'::jsonb) || e.value), '{}'::jsonb)
    into v_out from jsonb_each(v_names) e;
  return v_out;
end; $$;
revoke all on function private.erp_computed(uuid, uuid[]) from public, anon, authenticated;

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

  elsif p_field.type = 'names' then
    -- a list of {id, text}: 0-20 names, 1-200 characters each, no two equal by erp_name_key; an empty list = no value
    if v_t <> 'array' then perform private.erp_invalid('bad_value', p_field.id); end if;
    v_n := jsonb_array_length(p_value);
    if v_n = 0 then return null; end if;
    if v_n > 20 then perform private.erp_invalid('too_many_names', p_field.id, v_n::int); end if;
    v_out := '[]'::jsonb;
    for e in select x from jsonb_array_elements(p_value) x loop
      if jsonb_typeof(e) <> 'object' or (select count(*) from jsonb_object_keys(e)) <> 2 or not (e ?& array['id', 'text'])
         or jsonb_typeof(e -> 'id') <> 'string' or jsonb_typeof(e -> 'text') <> 'string'
         or (e ->> 'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        perform private.erp_invalid('bad_value', p_field.id); end if;
      v_id := lower(e ->> 'id');
      v_s := regexp_replace(e ->> 'text', '^\s+|\s+$', '', 'g');
      if v_s = '' or v_id = any(v_ids) then perform private.erp_invalid('bad_value', p_field.id); end if;
      if char_length(v_s) > 200 then perform private.erp_invalid('too_long', p_field.id); end if;
      if private.erp_name_key(v_s) = any(v_keep) then
        perform private.erp_invalid('name_twice', p_field.id, null, array[v_s]); end if;
      v_ids := v_ids || v_id; v_keep := v_keep || private.erp_name_key(v_s);
      v_out := v_out || jsonb_build_array(jsonb_build_object('id', v_id, 'text', v_s));
    end loop;
    return v_out;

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
    elsif f.type = 'names' then
      v_parts := v_parts || format('exists (select 1 from jsonb_array_elements(case jsonb_typeof(r.cells -> %1$L) when ''array'' then r.cells -> %1$L else ''[]''::jsonb end) nm where strpos(private.erp_name_key(nm ->> ''text''), %2$L) > 0)',
        f.id::text, private.erp_name_key(p_search));
    elsif f.type = 'person' then
      v_parts := v_parts || format('exists (select 1 from jsonb_array_elements_text(case jsonb_typeof(r.cells -> %2$L) when ''array'' then r.cells -> %2$L when ''string'' then jsonb_build_array(r.cells -> %2$L) else ''[]''::jsonb end) pe(v) join public.profiles p on p.id::text = pe.v where p.company_id = %1$L and strpos(lower(p.full_name), %3$L) > 0)',
        f.company_id::text, f.id::text, v_s);
    end if;
  end loop;
  return '(' || array_to_string(v_parts, ' or ') || ')';
end; $_$;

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
      when 'names' then array['empty','not_empty']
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
      -- a name that created rows keeps its text and stays while its rows live (A6)
      if v_f.type = 'names' then perform private.erp_names_check(p_row, v_f.id, v_old, v_new); end if;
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

create or replace function public.app_erp_change_type(p_field uuid, p_type text, p_config jsonb, p_dry_run boolean) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_fields; v_tbl public.erp_tables; v_ok boolean; v_cfg jsonb;
  v_in jsonb; v_dec int := 0; v_map jsonb := '{}'; v_opts jsonb := '[]'; v_n int := 0; v_s text; v_k text;
  r record; v_new jsonb; v_good int := 0; v_bad int := 0; v_fail jsonb := '[]'; v_changes jsonb := '[]'; e jsonb;
  v_ver int; v_rv int; v_fid text; v_names text[]; v_reason text;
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
    if v_f.type in ('created_at', 'created_by', 'updated_at', 'updated_by')
       or p_type in ('created_at', 'created_by', 'updated_at', 'updated_by') then
      perform private.erp_invalid('automatic_column', p_field); end if;
    -- links, lookups and rollups never change type, to or from (C5); a field a lookup / rollup reads keeps its type
    if v_f.type in ('link', 'lookup', 'rollup', 'formula', 'names') or p_type in ('link', 'lookup', 'rollup', 'formula', 'names') then
      perform private.erp_invalid('type_unsupported', p_field); end if;
    v_names := private.erp_field_users(array[p_field]);
    if v_names is not null then perform private.erp_invalid('in_use', p_field, array_length(v_names, 1), v_names); end if;
    if p_type is null or p_type not in ('text','long_text','number','money','currency','date','single_select',
        'multi_select','checkbox','person','auto_number','email','url','phone','percent','duration','rating',
        'province','city') then
      perform private.erp_invalid('bad_value', p_field); end if;
    if p_config is not null and jsonb_typeof(p_config) not in ('object', 'null') then
      perform private.erp_invalid('bad_value', p_field); end if;
    v_in := case when jsonb_typeof(p_config) = 'object' then p_config end;
    v_fid := p_field::text;

    v_ok := case
      when v_f.type in ('currency', 'auto_number') or p_type in ('currency', 'auto_number') then false
      when p_type = v_f.type then false
      when p_type = 'text' then true
      when p_type in ('long_text', 'date') then v_f.type = 'text'
      when p_type in ('email', 'url', 'phone') then v_f.type = 'text'
      when p_type in ('percent', 'rating') then v_f.type = 'number'
      when p_type = 'number' then v_f.type in ('text', 'money', 'percent')
      when p_type = 'money' then v_f.type = 'number'
      when p_type = 'single_select' then v_f.type in ('text', 'multi_select')
      when p_type = 'multi_select' then v_f.type = 'single_select'
      else false end;
    if not v_ok then perform private.erp_invalid('type_unsupported', p_field); end if;
    if v_tbl.primary_field_id = p_field and p_type not in ('text', 'number', 'date') then
      perform private.erp_invalid('primary_type', p_field); end if;

    -- the new config
    if p_type in ('single_select', 'multi_select') and v_f.type in ('single_select', 'multi_select') then
      v_cfg := v_f.config - 'default';
      -- the default follows: one id -> a one-item list; a list of exactly one id -> that id; several ids -> dropped
      if p_type = 'multi_select' and jsonb_typeof(v_f.config->'default') = 'string' then
        v_cfg := v_cfg || jsonb_build_object('default', jsonb_build_array(v_f.config->'default'));
      elsif p_type = 'single_select' and jsonb_typeof(v_f.config->'default') = 'array'
            and jsonb_array_length(v_f.config->'default') = 1 then
        v_cfg := v_cfg || jsonb_build_object('default', v_f.config->'default'->0);
      end if;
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
    elsif p_type in ('percent', 'rating') then
      v_cfg := private.erp_field_config(p_type, v_in, null, v_tbl.id, p_field);
    else
      v_cfg := private.erp_field_config(p_type, null, null, v_tbl.id, p_field);
    end if;
    if p_type in ('number', 'percent') then v_dec := coalesce((v_cfg ->> 'decimals')::int, 0); end if;
    -- a rating target carries its max in v_dec (erp_convert_cell)
    if p_type = 'rating' then v_dec := (v_cfg ->> 'max')::int; end if;
    v_reason := case
      when p_type in ('email', 'url', 'phone', 'percent', 'rating') then 'bad_' || p_type
      when p_type = 'number' and v_f.type = 'text' then 'not_number'
      when p_type = 'date' then 'not_date'
      when p_type = 'text' and v_f.type = 'long_text' then 'too_long'
      when p_type = 'single_select' and v_f.type = 'text' then 'no_option'
      when p_type = 'single_select' and v_f.type = 'multi_select' then 'several_options'
      else 'not_convertible' end;

    -- convert (rows locked in id order, after the table row)
    perform 1 from (select x.id from public.erp_rows x where x.table_id = v_tbl.id and x.deleted_at is null
                     order by x.id for update) l;
    for r in select x.id, x.cells -> v_fid as cell from public.erp_rows x
              where x.table_id = v_tbl.id and x.deleted_at is null and x.cells ? v_fid
              order by x.created_at, x.id loop
      v_new := private.erp_convert_cell(v_f.type, p_type, r.cell, v_f.config, v_dec, v_map);
      if v_new = 'null'::jsonb then
        v_bad := v_bad + 1;
        if v_bad <= 50 then v_fail := v_fail || jsonb_build_array(jsonb_build_object('row_id', r.id, 'value', r.cell,
          'name', private.erp_row_title(r.id), 'reason', v_reason)); end if;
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
      update public.erp_rows set cells = cells || jsonb_build_object(v_fid, e -> 'n'), version = version + 1
        where id = (e ->> 'id')::uuid returning version into v_rv;
      perform private.erp_log('row', (e ->> 'id')::uuid, v_tbl.id, (e ->> 'id')::uuid, p_field, 'update', v_rv,
        e -> 'o', e -> 'n', null);
    end loop;
    return private.erp_field_json(p_field);
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

create or replace function public.app_erp_save_field(p jsonb) RETURNS jsonb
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

