-- ERP tables engine (FR-102), plan Task 3: readers - bootstrap, table, rows query (validated filters, sort,
-- search, paging), row, history, people, access, grid prefs; Rial value; idempotency bound to the caller.
-- Spec: docs/specs/2026-12-01-erp-tables-core-design.md §7.1, §7.3, D10, D16, A4, A6, A7, A9.
-- Plan: docs/plans/2026-12-01-erp-tables-core.md, Task 3.

-- ================================================================ idempotency bound to the actor
alter table public.erp_ops add column actor uuid;

create or replace function private.erp_op_get(p_client_op uuid) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select o.result from public.erp_ops o
   where p_client_op is not null and o.company_id = private.erp_company() and o.client_op = p_client_op
     and o.actor is not null and o.actor = auth.uid();
$$;

create or replace function private.erp_op_put(p_client_op uuid, p_fn text, p_result jsonb) returns void
    language sql security definer
    set search_path to ''
    as $$
  insert into public.erp_ops(company_id, client_op, fn, result, actor)
  select private.erp_company(), p_client_op, p_fn, p_result, auth.uid() where p_client_op is not null
  on conflict do nothing;
$$;

-- ================================================================ access gate for readers without a table
create function private.erp_reader() returns boolean
    language sql stable security definer
    set search_path to ''
    as $$
  select private.erp_company() is not null
     and (private.erp_can_build()
          or (private.has_perm(auth.uid(), 'erp', 'read') and not private.is_test_account(auth.uid())));
$$;

-- ================================================================ Rial value (D10, A4)
-- {money_field_id: text} for every money field with show_rial whose currency cell has an entry and a rate.
create function private.erp_rial(p_table uuid, p_cells jsonb) returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare
  v_out jsonb := '{}'; v_co uuid := private.erp_company(); f record; v_cell jsonb; v_amt jsonb; v_rate numeric;
  v_deal jsonb; v_gen numeric; v_found boolean;
begin
  for f in select m.id, m.config from public.erp_fields m
            where m.table_id = p_table and m.type = 'money' and m.active and m.config->>'show_rial' = 'true' loop
    v_amt := p_cells -> f.id::text;
    if v_amt is null or jsonb_typeof(v_amt) <> 'number' then continue; end if;
    v_cell := p_cells -> (f.config->>'currency_field_id');
    if v_cell is null or jsonb_typeof(v_cell) <> 'object' or jsonb_typeof(v_cell->'c') is distinct from 'string' then
      continue; end if;
    select c.general_rate into v_gen from public.erp_currencies c
     where c.company_id = v_co and c.id::text = v_cell->>'c';
    v_found := found;
    if not v_found then continue; end if;
    v_deal := v_cell->'r';
    v_rate := coalesce(case when jsonb_typeof(v_deal) = 'number' then (v_deal #>> '{}')::numeric end, v_gen);
    if v_rate is null then continue; end if;
    v_out := v_out || jsonb_build_object(f.id::text, round((v_amt #>> '{}')::numeric * v_rate)::text);
  end loop;
  return v_out;
end; $$;

create or replace function private.erp_row_json(r public.erp_rows) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select jsonb_build_object('id', r.id, 'version', r.version, 'auto_no', r.auto_no, 'cells', r.cells,
    'created_at', r.created_at, 'created_by', r.created_by, 'updated_at', r.updated_at, 'updated_by', r.updated_by)
    || case when private.erp_rial(r.table_id, r.cells) = '{}'::jsonb then '{}'::jsonb
            else jsonb_build_object('rial', private.erp_rial(r.table_id, r.cells)) end;
$$;

-- People named by person cells of the given row JSON array: {id: {id, full_name, active}}
create function private.erp_people_of(p_table uuid, p_rows jsonb) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select coalesce(jsonb_object_agg(p.id::text, jsonb_build_object('id', p.id, 'full_name', p.full_name,
           'active', p.active)), '{}'::jsonb)
    from public.profiles p
   where p.company_id = private.erp_company()
     and p.id::text in (select e->'cells'->>(f.id::text)
                          from jsonb_array_elements(p_rows) e
                          cross join (select id from public.erp_fields where table_id = p_table and type = 'person') f
                         where e->'cells'->>(f.id::text) is not null);
$$;

-- ================================================================ query validation and SQL building
-- Every failure is erp: invalid input / bad_query. Field ids are cast to uuid and used only as %L literals.
create function private.erp_query_field(p_table uuid, p_val jsonb) returns public.erp_fields
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_id uuid; v_f public.erp_fields;
begin
  if jsonb_typeof(p_val) is distinct from 'string' then perform private.erp_invalid('bad_query'); end if;
  begin v_id := (p_val #>> '{}')::uuid;
  exception when invalid_text_representation then perform private.erp_invalid('bad_query'); end;
  select * into v_f from public.erp_fields f where f.id = v_id and f.table_id = p_table and f.active;
  if not found then perform private.erp_invalid('bad_query'); end if;
  return v_f;
end; $$;

-- ORDER BY items (without tie-break) for a sort array, '' when empty.
create function private.erp_query_order(p_table uuid, p_sort jsonb) returns text
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare
  s jsonb; v_f public.erp_fields; v_dir text; v_c text; v_k text; v_e text; v_ids text[]; v_arr text;
  v_parts text[] := '{}';
begin
  if p_sort is null then return ''; end if;
  if jsonb_typeof(p_sort) <> 'array' or jsonb_array_length(p_sort) > 3 then perform private.erp_invalid('bad_query'); end if;
  for s in select x from jsonb_array_elements(p_sort) x loop
    if jsonb_typeof(s) <> 'object' then perform private.erp_invalid('bad_query'); end if;
    v_f := private.erp_query_field(p_table, s->'field');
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
      when 'date' then format('((r.cells ->> %s) collate "C")', v_k)
      when 'single_select' then format('array_position(%s, r.cells ->> %s)', v_arr, v_k)
      when 'multi_select' then format('array_position(%s, %s ->> 0)', v_arr, v_c)
      when 'checkbox' then format('(case when %s is not null then 0 else 1 end)', v_c)
      when 'person' then format('(select p.full_name collate "fa-IR-x-icu" from public.profiles p where p.id::text = (r.cells ->> %s))', v_k)
      when 'currency' then format('(select cu.position from public.erp_currencies cu where cu.company_id = %L and cu.id::text = (%s ->> ''c''))',
        v_f.company_id::text, v_c)
    end;
    v_parts := v_parts || (v_e || ' ' || v_dir || ' nulls last');
  end loop;
  return array_to_string(v_parts, ', ');
end; $$;

-- WHERE fragment (alias r) for a filter {mode, conds}; 'true' when empty.
create function private.erp_query_where(p_table uuid, p_filter jsonb) returns text
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare
  v_mode text := 'and'; v_conds jsonb; cd jsonb; v_f public.erp_fields; v_op text; v_val jsonb; v_c text; v_ops text[];
  v_kind text; v_frag text; v_parts text[] := '{}'; v_txt text; v_arr text; v_d date; v_s text; v_cmp text;
  v_me uuid := auth.uid(); v_n int;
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
      when 'person' then array['any_of','none_of','me','empty','not_empty']
      when 'currency' then array['any_of','empty']
    end;
    if not (v_op = any(v_ops)) then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_c := format('(r.cells -> %L)', v_f.id::text);
    if v_op in ('empty', 'not_empty', 'checked', 'not_checked', 'me') then
      v_kind := 'none';
    elsif v_f.type in ('text', 'long_text') then v_kind := 'text';
    elsif v_f.type in ('number', 'money', 'auto_number') then v_kind := 'num';
    elsif v_f.type = 'date' then v_kind := 'date';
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
        when 'me' then format('%s = %L::jsonb', v_c, to_jsonb(v_me::text)::text)
      end;
    elsif v_kind = 'text' then
      v_txt := replace(replace(replace(v_s, chr(92), chr(92) || chr(92)), '%', chr(92) || '%'), '_', chr(92) || '_');
      v_frag := case v_op
        when 'contains' then format('((%s #>> ''{}'') ilike %L escape %L)', v_c, '%' || v_txt || '%', chr(92))
        when 'not_contains' then format('(%s is null or not ((%s #>> ''{}'') ilike %L escape %L))', v_c, v_c, '%' || v_txt || '%', chr(92))
        when 'is' then format('((%s #>> ''{}'') = %L)', v_c, v_s)
        when 'is_not' then format('(%s is null or (%s #>> ''{}'') <> %L)', v_c, v_c, v_s)
      end;
    elsif v_kind = 'num' then
      v_cmp := case v_op when 'eq' then '=' when 'ne' then '<>' when 'lt' then '<' when 'lte' then '<='
                         when 'gt' then '>' else '>=' end;
      v_frag := format('(%s %s %L::numeric)',
        case when v_f.type = 'auto_number' then 'r.auto_no'
             else format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c) end,
        v_cmp, v_val #>> '{}');
    elsif v_kind = 'date' then
      v_cmp := case v_op when 'is' then '=' when 'before' then '<' when 'after' then '>'
                         when 'on_or_before' then '<=' else '>=' end;
      v_frag := format('((%s #>> ''{}'') %s %L)', v_c, v_cmp, v_val #>> '{}');
    else
      v_arr := format('%L::text[]', (select array_agg(x #>> '{}')::text from jsonb_array_elements(v_val) x));
      if v_f.type = 'currency' then v_c := format('(%s -> ''c'')', v_c); end if;
      v_frag := case v_op
        when 'any_of' then format('(%s ?| %s)', v_c, v_arr)
        when 'all_of' then format('(%s ?& %s)', v_c, v_arr)
        when 'none_of' then format('(%s is null or not (%s ?| %s))', v_c, v_c, v_arr)
      end;
    end if;
    if v_frag is null then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_parts := v_parts || ('(' || v_frag || ')');
  end loop;
  if coalesce(array_length(v_parts, 1), 0) = 0 then return 'true'; end if;
  return '(' || array_to_string(v_parts, case v_mode when 'or' then ' or ' else ' and ' end) || ')';
end; $$;

-- Case-folded "contains" over text, long text, option names, person names and the auto-number.
create function private.erp_query_search(p_table uuid, p_search text) returns text
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_s text := lower(btrim(coalesce(p_search, ''))); f record; v_ids text[]; v_parts text[] := '{}';
begin
  if v_s = '' then return 'true'; end if;
  v_parts := v_parts || format('strpos(r.auto_no::text, %L) > 0', v_s);
  for f in select * from public.erp_fields x where x.table_id = p_table and x.active loop
    if f.type in ('text', 'long_text') then
      v_parts := v_parts || format('strpos(lower(r.cells ->> %L), %L) > 0', f.id::text, v_s);
    elsif f.type in ('single_select', 'multi_select') then
      select array_agg(o->>'id') into v_ids
        from jsonb_array_elements(coalesce(f.config->'options', '[]'::jsonb)) o
       where strpos(lower(coalesce(o->>'name_fa', '')), v_s) > 0 or strpos(lower(coalesce(o->>'name_en', '')), v_s) > 0;
      if v_ids is not null then
        v_parts := v_parts || format('(r.cells -> %L) ?| %L::text[]', f.id::text, v_ids::text);
      end if;
    elsif f.type = 'person' then
      v_parts := v_parts || format('exists (select 1 from public.profiles p where p.company_id = %L and p.id::text = (r.cells ->> %L) and strpos(lower(p.full_name), %L) > 0)',
        f.company_id::text, f.id::text, v_s);
    end if;
  end loop;
  return '(' || array_to_string(v_parts, ' or ') || ')';
end; $$;

-- Validates a stored / sent grid view: sort and filter like a query (used by save_grid_prefs).
create function private.erp_query_check(p_table uuid, p_sort jsonb, p_filter jsonb) returns void
    language plpgsql stable security definer
    set search_path to ''
    as $$
begin
  perform private.erp_query_order(p_table, p_sort);
  perform private.erp_query_where(p_table, p_filter);
end; $$;

-- ================================================================ bootstrap
create function public.app_erp_bootstrap() returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_build boolean; v_mods jsonb; v_tabs jsonb; v_cur jsonb;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_build := private.erp_can_build();
  select coalesce(jsonb_agg(t.j order by t.position, t.created_at, t.id), '[]'::jsonb) into v_tabs
    from (select x.id, x.position, x.created_at,
                 private.erp_table_json(x.id)
                   || jsonb_build_object('access', case when private.erp_can(x.id, 'edit') then 'edit' else 'view' end) as j
            from public.erp_tables x
           where x.company_id = v_co and private.erp_can(x.id, 'view')) t;
  select coalesce(jsonb_agg(private.erp_module_json(m.id) order by m.position, m.created_at, m.id), '[]'::jsonb) into v_mods
    from public.erp_modules m
   where m.company_id = v_co
     and (v_build or (m.retired_at is null
                      and exists (select 1 from jsonb_array_elements(v_tabs) e where e->>'module_id' = m.id::text)));
  select coalesce(jsonb_agg(private.erp_currency_json(c.id) order by c.position, c.iso_code, c.id), '[]'::jsonb) into v_cur
    from public.erp_currencies c where c.company_id = v_co;
  return jsonb_build_object('caps', jsonb_build_object('build', v_build), 'me', auth.uid(),
    'modules', v_mods, 'tables', v_tabs, 'currencies', v_cur);
end; $$;

-- ================================================================ table + fields + prefs
create function public.app_erp_table(p_table uuid) returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare
  v_build boolean; v_prefs jsonb; v_fields jsonb;
  v_def jsonb := '{"sort":[],"filter":{"mode":"and","conds":[]},"hidden":[],"widths":{}}'::jsonb;
begin
  if not private.erp_can(p_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_build := private.erp_can_build();
  select coalesce(jsonb_agg(case when f.active or v_build then private.erp_field_json(f.id)
                                 else jsonb_build_object('id', f.id, 'name_fa', f.name_fa, 'name_en', f.name_en,
                                        'type', f.type, 'active', false) end
                            order by f.position, f.created_at, f.id), '[]'::jsonb) into v_fields
    from public.erp_fields f where f.table_id = p_table;
  select v_def || g.prefs into v_prefs from public.erp_grid_prefs g where g.user_id = auth.uid() and g.table_id = p_table;
  return private.erp_table_json(p_table)
    || jsonb_build_object('access', case when private.erp_can(p_table, 'edit') then 'edit' else 'view' end,
         'fields', v_fields, 'prefs', coalesce(v_prefs, v_def), 'build', v_build);
end; $$;

create function public.app_erp_save_grid_prefs(p_table uuid, p jsonb) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
declare v_h jsonb; v_w jsonb; k text; v_n numeric; v_ok int; v_clean jsonb;
begin
  if not private.erp_can(p_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_query'); end if;
  perform private.erp_query_check(p_table, coalesce(p->'sort', '[]'::jsonb),
    coalesce(p->'filter', '{"mode":"and","conds":[]}'::jsonb));
  v_h := coalesce(p->'hidden', '[]'::jsonb);
  if jsonb_typeof(v_h) <> 'array' then perform private.erp_invalid('bad_query'); end if;
  if exists (select 1 from jsonb_array_elements(v_h) x where jsonb_typeof(x) <> 'string'
               or not exists (select 1 from public.erp_fields f where f.table_id = p_table and f.id::text = x #>> '{}')) then
    perform private.erp_invalid('bad_query'); end if;
  v_w := coalesce(p->'widths', '{}'::jsonb);
  if jsonb_typeof(v_w) <> 'object' then perform private.erp_invalid('bad_query'); end if;
  for k in select key from jsonb_each(v_w) loop
    if jsonb_typeof(v_w->k) <> 'number' or (v_w->>k)::numeric not between 60 and 600
       or not exists (select 1 from public.erp_fields f where f.table_id = p_table and f.id::text = k) then
      perform private.erp_invalid('bad_query'); end if;
  end loop;
  v_clean := jsonb_build_object('sort', coalesce(p->'sort', '[]'::jsonb),
    'filter', coalesce(p->'filter', '{"mode":"and","conds":[]}'::jsonb), 'hidden', v_h, 'widths', v_w);
  insert into public.erp_grid_prefs(user_id, table_id, prefs) values (auth.uid(), p_table, v_clean)
    on conflict (user_id, table_id) do update set prefs = excluded.prefs, updated_at = now();
end; $$;

-- ================================================================ rows
create function public.app_erp_rows(p_table uuid, p_query jsonb) returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); q jsonb := coalesce(p_query, '{}'::jsonb); v_limit int := 50; v_offset bigint := 0;
  v_search text := ''; v_where text; v_order text; v_sch text; v_base text; v_total bigint; v_rows jsonb; v_n numeric;
begin
  if v_co is null or not private.erp_can(p_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(q) <> 'object' then perform private.erp_invalid('bad_query'); end if;
  if q ? 'limit' then
    if jsonb_typeof(q->'limit') <> 'number' then perform private.erp_invalid('bad_query'); end if;
    v_n := (q->>'limit')::numeric;
    if v_n <> trunc(v_n) or v_n < 1 or v_n > 100 then perform private.erp_invalid('bad_query'); end if;
    v_limit := v_n::int;
  end if;
  if q ? 'offset' then
    if jsonb_typeof(q->'offset') <> 'number' then perform private.erp_invalid('bad_query'); end if;
    v_n := (q->>'offset')::numeric;
    if v_n <> trunc(v_n) or v_n < 0 or v_n > 1000000000 then perform private.erp_invalid('bad_query'); end if;
    v_offset := v_n::bigint;
  end if;
  if q ? 'search' then
    if jsonb_typeof(q->'search') <> 'string' or char_length(q->>'search') > 200 then
      perform private.erp_invalid('bad_query'); end if;
    v_search := q->>'search';
  end if;
  v_order := private.erp_query_order(p_table, q->'sort');
  v_where := private.erp_query_where(p_table, q->'filter');
  v_sch := private.erp_query_search(p_table, v_search);
  v_base := format('from public.erp_rows r where r.table_id = %L and r.company_id = %L and r.deleted_at is null and %s and %s',
    p_table::text, v_co::text, v_where, v_sch);
  execute 'select count(*) ' || v_base into v_total;
  v_order := case when v_order = '' then '' else v_order || ', ' end || 'r.auto_no asc nulls last, r.created_at asc, r.id asc';
  execute format('select coalesce(jsonb_agg(private.erp_row_json(e) order by s.rn), ''[]''::jsonb) '
    || 'from (select r.id, row_number() over (order by %s) rn %s order by %s limit %s offset %s) s '
    || 'join public.erp_rows e on e.id = s.id', v_order, v_base, v_order, v_limit, v_offset) into v_rows;
  return jsonb_build_object('rows', v_rows, 'total', v_total, 'people', private.erp_people_of(p_table, v_rows));
end; $$;

create function public.app_erp_row(p_row uuid) returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_r public.erp_rows; v_j jsonb;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_r from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can(v_r.table_id, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if v_r.deleted_at is not null then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  v_j := private.erp_row_json(v_r);
  return jsonb_build_object('row', v_j, 'people', private.erp_people_of(v_r.table_id, jsonb_build_array(v_j)));
end; $$;

create function public.app_erp_row_history(p_row uuid, p_before_seq bigint default null, p_limit int default 50)
    returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_r public.erp_rows; v_lim int := least(100, greatest(1, coalesce(p_limit, 50)));
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_r from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can(v_r.table_id, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if v_r.deleted_at is not null and not private.erp_can_build() then
    raise exception 'erp: not found' using errcode = 'P0002'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('seq', h.seq::text, 'at', h.at,
           'actor_name', coalesce(pr.full_name, ''),
           'op', case h.op when 'create' then 'create' when 'delete' then 'delete' else 'update' end,
           'field_id', h.field_id,
           'old', case when h.op in ('create', 'delete') then null else h.old end,
           'new', case when h.op in ('create', 'delete') then null else h.new end) order by h.seq desc)
      from (select c.* from public.erp_changes c
             where c.row_id = p_row and c.company_id = v_co and (p_before_seq is null or c.seq < p_before_seq)
             order by c.seq desc limit v_lim) h
      left join public.profiles pr on pr.id = h.actor), '[]'::jsonb);
end; $$;

-- ================================================================ people + access
create function public.app_erp_people(p_search text default '', p_limit int default 20) returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_lim int := least(50, greatest(1, coalesce(p_limit, 20)));
  v_k text := private.erp_name_key(p_search);
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'full_name', t.full_name, 'active', t.active)
                                    order by t.full_name collate "fa-IR-x-icu", t.id)
      from (select p.id, p.full_name, p.active from public.profiles p
             where p.company_id = v_co and p.active and not private.is_test_account(p.id)
               and strpos(private.erp_name_key(p.full_name), v_k) > 0
             order by p.full_name collate "fa-IR-x-icu", p.id limit v_lim) t), '[]'::jsonb);
end; $$;

create function public.app_erp_access(p_table uuid) returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company();
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if not exists (select 1 from public.erp_tables t where t.id = p_table and t.company_id = v_co) then
    raise exception 'erp: not found' using errcode = 'P0002'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('role_id', r.id, 'name', r.name,
           'erp', exists (select 1 from public.role_permissions rp where rp.role_id = r.id and rp.permission = 'erp'),
           'level', a.level) order by r.name, r.id)
      from public.roles r
      left join public.erp_table_access a on a.table_id = p_table and a.role_id = r.id
     where r.company_id = v_co), '[]'::jsonb);
end; $$;

-- ================================================================ grants
revoke all on function private.erp_reader(), private.erp_rial(uuid, jsonb), private.erp_people_of(uuid, jsonb),
  private.erp_query_field(uuid, jsonb), private.erp_query_order(uuid, jsonb), private.erp_query_where(uuid, jsonb),
  private.erp_query_search(uuid, text), private.erp_query_check(uuid, jsonb, jsonb)
  from public, anon, authenticated;
revoke all on function public.app_erp_bootstrap(), public.app_erp_table(uuid), public.app_erp_save_grid_prefs(uuid, jsonb),
  public.app_erp_rows(uuid, jsonb), public.app_erp_row(uuid), public.app_erp_row_history(uuid, bigint, int),
  public.app_erp_people(text, int), public.app_erp_access(uuid) from public, anon;
grant execute on function public.app_erp_bootstrap(), public.app_erp_table(uuid), public.app_erp_save_grid_prefs(uuid, jsonb),
  public.app_erp_rows(uuid, jsonb), public.app_erp_row(uuid), public.app_erp_row_history(uuid, bigint, int),
  public.app_erp_people(text, int), public.app_erp_access(uuid) to authenticated;
