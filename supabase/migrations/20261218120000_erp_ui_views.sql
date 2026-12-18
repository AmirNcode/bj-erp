-- ERP UI redesign (docs/ERP-UI.md, handoff 2026-12-17): saved views, remembered screen choices, home counts,
-- footer totals and group counts, automation last run and recent runs, "Created by me" and quick filters.
-- Reader changes keep every old key; app_erp_work keeps its first two arguments, so the running app works
-- unchanged until the swap.

-- ================================================================ tables
-- A saved view of one table. owner null = shared (admins make them); otherwise the person's own.
create table public.erp_views (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null,
  table_id uuid not null references public.erp_tables(id) on delete cascade,
  owner uuid references auth.users(id) on delete cascade,
  name_en text not null,
  name_fa text,
  config jsonb not null default '{}' check (jsonb_typeof(config) = 'object'),
  position integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  constraint erp_views_name_en_check check (char_length(btrim(name_en)) between 1 and 80),
  constraint erp_views_name_fa_check check (name_fa is null or char_length(name_fa) <= 80)
);
create index erp_views_table_idx on public.erp_views(table_id, owner);

-- One row per person: tiles or list on the ERP home, open / closed phone sections.
create table public.erp_ui_prefs (
  user_id uuid primary key references auth.users(id) on delete cascade,
  prefs jsonb not null default '{}' check (jsonb_typeof(prefs) = 'object'),
  updated_at timestamptz not null default now()
);

alter table public.erp_views enable row level security;
alter table public.erp_ui_prefs enable row level security;
revoke all on public.erp_views, public.erp_ui_prefs from public, anon, authenticated;

-- "Last run" reads erp_changes by rule.
create index erp_changes_automation_idx on public.erp_changes(automation_id, at desc) where automation_id is not null;

-- ================================================================ grid / view settings
-- Checks and cleans one settings object: the grid prefs of before (sort, filter, hidden, widths, shown) plus
-- kind (grid | group | calendar), order (field ids), group and date (a field each), and, in a person's own
-- prefs only, view_id + tweaked. Raises bad_query on anything wrong; returns only known keys.
create function private.erp_grid_config(p_table uuid, p jsonb, p_personal boolean) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_h jsonb; v_w jsonb; v_sh jsonb; v_o jsonb; k text; v_n numeric; v_kind text; v_g text; v_d text;
  v_out jsonb;
begin
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_query'); end if;
  p := private.erp_prefs_clean(p_table, p);
  perform private.erp_query_check(p_table, coalesce(p->'sort', '[]'::jsonb),
    coalesce(p->'filter', '{"mode":"and","conds":[]}'::jsonb));
  v_h := coalesce(p->'hidden', '[]'::jsonb);
  if jsonb_typeof(v_h) <> 'array' or jsonb_array_length(v_h) > 200
     or jsonb_array_length(v_h) <> (select count(distinct x) from jsonb_array_elements(v_h) x) then
    perform private.erp_invalid('bad_query'); end if;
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
  v_sh := coalesce(p->'shown', '[]'::jsonb);
  if jsonb_typeof(v_sh) <> 'array' then perform private.erp_invalid('bad_query'); end if;
  v_o := coalesce(p->'order', '[]'::jsonb);
  if jsonb_typeof(v_o) <> 'array' or jsonb_array_length(v_o) > 200
     or jsonb_array_length(v_o) <> (select count(distinct x) from jsonb_array_elements(v_o) x) then
    perform private.erp_invalid('bad_query'); end if;
  if exists (select 1 from jsonb_array_elements(v_o) x where jsonb_typeof(x) <> 'string'
               or not exists (select 1 from public.erp_fields f where f.table_id = p_table and f.id::text = x #>> '{}')) then
    perform private.erp_invalid('bad_query'); end if;
  v_kind := coalesce(p->>'kind', 'grid');
  if v_kind not in ('grid', 'group', 'calendar') or (p ? 'kind' and jsonb_typeof(p->'kind') <> 'string') then
    perform private.erp_invalid('bad_query'); end if;
  if p->'group' is not null and jsonb_typeof(p->'group') <> 'null' then
    v_g := p->>'group';
    if jsonb_typeof(p->'group') <> 'string' or not exists (
         select 1 from public.erp_fields f where f.table_id = p_table and f.id::text = v_g
            and (f.type in ('single_select', 'checkbox', 'province', 'city')
                 or (f.type = 'person' and coalesce(f.config->>'multiple', 'false') <> 'true'))) then
      perform private.erp_invalid('bad_query'); end if;
  end if;
  if p->'date' is not null and jsonb_typeof(p->'date') <> 'null' then
    v_d := p->>'date';
    if jsonb_typeof(p->'date') <> 'string' or not exists (
         select 1 from public.erp_fields f where f.table_id = p_table and f.id::text = v_d
            and f.type in ('date', 'created_at', 'updated_at')) then
      perform private.erp_invalid('bad_query'); end if;
  end if;
  v_out := jsonb_build_object('sort', coalesce(p->'sort', '[]'::jsonb),
    'filter', coalesce(p->'filter', '{"mode":"and","conds":[]}'::jsonb), 'hidden', v_h, 'widths', v_w, 'shown', v_sh,
    'kind', v_kind, 'order', v_o, 'group', to_jsonb(v_g), 'date', to_jsonb(v_d));
  if p_personal then
    if p->'view_id' is not null and jsonb_typeof(p->'view_id') <> 'null' then
      if jsonb_typeof(p->'view_id') <> 'string' or not exists (
           select 1 from public.erp_views v where v.id::text = p->>'view_id' and v.table_id = p_table
              and (v.owner is null or v.owner = auth.uid())) then
        perform private.erp_invalid('bad_query'); end if;
      v_out := v_out || jsonb_build_object('view_id', p->'view_id');
    end if;
    if p ? 'tweaked' then
      if jsonb_typeof(p->'tweaked') <> 'boolean' then perform private.erp_invalid('bad_query'); end if;
      v_out := v_out || jsonb_build_object('tweaked', p->'tweaked');
    end if;
  end if;
  return v_out;
end; $$;
revoke all on function private.erp_grid_config(uuid, jsonb, boolean) from public, anon, authenticated;

-- The person's own settings for a table: same as before, now also view_id, tweaked and the new keys.
create or replace function public.app_erp_save_grid_prefs(p_table uuid, p jsonb) returns void
language plpgsql security definer set search_path to '' as $$
declare v_clean jsonb;
begin
  if not private.erp_can(p_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_clean := private.erp_grid_config(p_table, p, true);
  insert into public.erp_grid_prefs(user_id, table_id, prefs) values (auth.uid(), p_table, v_clean)
    on conflict (user_id, table_id) do update set prefs = excluded.prefs, updated_at = now();
end; $$;

-- ================================================================ views
create function private.erp_view_json(v public.erp_views) returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('id', v.id, 'table_id', v.table_id, 'shared', v.owner is null, 'name_en', v.name_en,
    'name_fa', v.name_fa, 'config', private.erp_prefs_clean(v.table_id, v.config), 'position', v.position,
    'updated_at', v.updated_at);
$$;
revoke all on function private.erp_view_json(public.erp_views) from public, anon, authenticated;

-- Shared views of the table, then the caller's own.
create function private.erp_views_of(p_table uuid) returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(private.erp_view_json(v) order by (v.owner is not null), v.position, v.created_at, v.id), '[]'::jsonb)
    from public.erp_views v where v.table_id = p_table and (v.owner is null or v.owner = auth.uid());
$$;
revoke all on function private.erp_views_of(uuid) from public, anon, authenticated;

-- p: {id?, table_id, shared, name_en, name_fa?, config, position?}. Shared views: builders only; own views:
-- anyone who can see the table. Only the owner (or a builder, for shared) changes a view.
create function public.app_erp_save_view(p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare v_co uuid := private.erp_company(); v_old public.erp_views; v_new public.erp_views; v_table uuid;
  v_shared boolean; v_en text; v_fa text; v_cfg jsonb; v_pos int;
begin
  if v_co is null or jsonb_typeof(p) is distinct from 'object' then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p ? 'id' and jsonb_typeof(p->'id') <> 'null' then
    select * into v_old from public.erp_views v where v.id::text = p->>'id' and v.company_id = v_co;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    v_table := v_old.table_id; v_shared := v_old.owner is null;
    if (v_shared and not private.erp_can_build()) or (not v_shared and v_old.owner is distinct from auth.uid()) then
      raise exception 'erp: forbidden' using errcode = '42501'; end if;
  else
    begin v_table := (p->>'table_id')::uuid;
    exception when others then perform private.erp_invalid('bad_value'); end;
    v_shared := coalesce((p->>'shared')::boolean, false);
    if v_shared and not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  end if;
  if not private.erp_can(v_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_en := btrim(coalesce(p->>'name_en', v_old.name_en, ''));
  v_fa := nullif(btrim(coalesce(p->>'name_fa', case when p ? 'name_fa' then '' else v_old.name_fa end, '')), '');
  if char_length(v_en) = 0 then perform private.erp_invalid('name_required'); end if;
  if char_length(v_en) > 80 or char_length(coalesce(v_fa, '')) > 80 then perform private.erp_invalid('too_long'); end if;
  v_cfg := case when p ? 'config' then private.erp_grid_config(v_table, p->'config', false) else v_old.config end;
  v_pos := coalesce((p->>'position')::int, v_old.position,
    (select coalesce(max(v.position) + 1, 0) from public.erp_views v where v.table_id = v_table
       and (case when v_shared then v.owner is null else v.owner = auth.uid() end)));
  if v_old.id is null then
    insert into public.erp_views(company_id, table_id, owner, name_en, name_fa, config, position, created_by)
      values (v_co, v_table, case when v_shared then null else auth.uid() end, v_en, v_fa, coalesce(v_cfg, '{}'), v_pos, auth.uid())
      returning * into v_new;
  else
    update public.erp_views set name_en = v_en, name_fa = v_fa, config = coalesce(v_cfg, '{}'), position = v_pos,
           updated_at = now()
     where id = v_old.id returning * into v_new;
  end if;
  return private.erp_view_json(v_new);
end; $$;
revoke all on function public.app_erp_save_view(jsonb) from public, anon;
grant execute on function public.app_erp_save_view(jsonb) to authenticated;

create function public.app_erp_delete_view(p_id uuid) returns void
language plpgsql security definer set search_path to '' as $$
declare v public.erp_views;
begin
  select * into v from public.erp_views x where x.id = p_id and x.company_id = private.erp_company();
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if (v.owner is null and not private.erp_can_build()) or (v.owner is not null and v.owner is distinct from auth.uid()) then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  delete from public.erp_views where id = p_id;
end; $$;
revoke all on function public.app_erp_delete_view(uuid) from public, anon;
grant execute on function public.app_erp_delete_view(uuid) to authenticated;

-- app_erp_table: + views.
create or replace function public.app_erp_table(p_table uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare
  v_build boolean; v_prefs jsonb; v_fields jsonb;
  v_def jsonb := '{"sort":[],"filter":{"mode":"and","conds":[]},"hidden":[],"widths":{},"shown":[]}'::jsonb;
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
    || jsonb_build_object('access', case when private.erp_can(p_table, 'edit') then 'edit'
                                         when private.erp_can(p_table, 'form') then 'form' else 'view' end,
         'fields', v_fields, 'prefs', private.erp_prefs_clean(p_table, coalesce(v_prefs, v_def)), 'build', v_build,
         'linked', private.erp_linked_defs(p_table),
         'auto_seq', (select t.auto_seq from public.erp_tables t where t.id = p_table),
         'has_rows', exists (select 1 from public.erp_rows r where r.table_id = p_table),
         'views', private.erp_views_of(p_table));
end; $$;

-- ================================================================ remembered screen choices
-- p: {home?: 'tiles'|'list', sections?: {key: boolean}}. Sections merge into what is stored.
create function public.app_erp_save_ui_prefs(p jsonb) returns void
language plpgsql security definer set search_path to '' as $$
declare v_old jsonb; v_out jsonb; k text;
begin
  if auth.uid() is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  select prefs into v_old from public.erp_ui_prefs where user_id = auth.uid();
  v_out := coalesce(v_old, '{}'::jsonb);
  if p ? 'home' then
    if p->>'home' not in ('tiles', 'list') then perform private.erp_invalid('bad_value'); end if;
    v_out := v_out || jsonb_build_object('home', p->'home');
  end if;
  if p ? 'sections' then
    if jsonb_typeof(p->'sections') <> 'object' then perform private.erp_invalid('bad_value'); end if;
    for k in select key from jsonb_each(p->'sections') loop
      if char_length(k) > 80 or jsonb_typeof(p->'sections'->k) <> 'boolean' then perform private.erp_invalid('bad_value'); end if;
    end loop;
    v_out := jsonb_set(v_out, '{sections}', coalesce(v_out->'sections', '{}'::jsonb) || (p->'sections'));
    if (select count(*) from jsonb_object_keys(v_out->'sections')) > 300 then perform private.erp_invalid('bad_value'); end if;
  end if;
  insert into public.erp_ui_prefs(user_id, prefs) values (auth.uid(), v_out)
    on conflict (user_id) do update set prefs = excluded.prefs, updated_at = now();
end; $$;
revoke all on function public.app_erp_save_ui_prefs(jsonb) from public, anon;
grant execute on function public.app_erp_save_ui_prefs(jsonb) to authenticated;

-- ================================================================ bootstrap: + counts per table, + ui
create or replace function public.app_erp_bootstrap() returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_co uuid := private.erp_company(); v_build boolean; v_mods jsonb; v_tabs jsonb; v_cur jsonb; v_forms jsonb;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_build := private.erp_can_build();
  select coalesce(jsonb_agg(t.j order by t.position, t.created_at, t.id), '[]'::jsonb) into v_tabs
    from (select x.id, x.position, x.created_at,
                 private.erp_table_json(x.id)
                   || jsonb_build_object('access', case when private.erp_can(x.id, 'edit') then 'edit'
                                                        when private.erp_can(x.id, 'form') then 'form' else 'view' end,
                        'counts', jsonb_build_object(
                          'rows', (select count(*) from public.erp_rows r where r.table_id = x.id and r.deleted_at is null),
                          'forms', (select count(*) from public.erp_forms f where f.table_id = x.id and f.active),
                          'automations', case when v_build then
                            (select count(*) from public.erp_automations a where a.table_id = x.id and a.active) end)) as j
            from public.erp_tables x
           where x.company_id = v_co and private.erp_can(x.id, 'view')) t;
  select coalesce(jsonb_agg(private.erp_module_json(m.id) order by m.position, m.created_at, m.id), '[]'::jsonb) into v_mods
    from public.erp_modules m
   where m.company_id = v_co
     and (v_build or (m.retired_at is null
                      and exists (select 1 from jsonb_array_elements(v_tabs) e where e->>'module_id' = m.id::text)));
  select coalesce(jsonb_agg(private.erp_currency_json(c.id) order by c.position, c.iso_code, c.id), '[]'::jsonb) into v_cur
    from public.erp_currencies c where c.company_id = v_co;
  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'table_id', f.table_id, 'kind', f.kind, 'name_fa', f.name_fa,
           'name_en', f.name_en, 'position', f.position, 'active', f.active)
         order by f.table_id, f.position, f.created_at, f.id), '[]'::jsonb) into v_forms
    from public.erp_forms f
   where f.company_id = v_co and (v_build or (f.active and private.erp_can_form(f.id)));
  return jsonb_build_object('caps', jsonb_build_object('build', v_build), 'me', auth.uid(),
    'modules', v_mods, 'tables', v_tabs, 'currencies', v_cur, 'forms', v_forms,
    'places', case when exists (select 1 from public.erp_fields f where f.company_id = v_co and f.type in ('province', 'city'))
                   then private.erp_places(v_co) else null end,
    'ui', coalesce((select u.prefs from public.erp_ui_prefs u where u.user_id = auth.uid()), '{}'::jsonb));
end; $$;

-- ================================================================ rows: + totals, + group counts
-- q.totals: up to 10 field ids (number, money, percent, duration, rating) summed over the whole filtered set;
-- money sums are split by the currency of each row ({"<currency id>": n}, "" = no currency); others {"": n}.
-- q.group: one field id; groups = [{v, n}] over the filtered set (v null = empty).
create or replace function public.app_erp_rows(p_table uuid, p_query jsonb) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); q jsonb := coalesce(p_query, '{}'::jsonb); v_limit int := 50; v_offset bigint := 0;
  v_search text := ''; v_where text; v_order text; v_sch text; v_base text; v_total bigint; v_rows jsonb; v_n numeric;
  v_ids uuid[]; v_comp jsonb; v_totals jsonb := null; v_groups jsonb := null; v_f public.erp_fields; v_t jsonb; x jsonb;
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
  select coalesce(array_agg((e ->> 'id')::uuid), '{}'::uuid[]) into v_ids from jsonb_array_elements(v_rows) e;
  v_comp := private.erp_computed(p_table, v_ids);
  if v_comp <> '{}'::jsonb then
    select coalesce(jsonb_agg(case when v_comp ? (t.e ->> 'id') then t.e || jsonb_build_object('computed', v_comp -> (t.e ->> 'id')) else t.e end
                              order by t.o), '[]'::jsonb)
      into v_rows from jsonb_array_elements(v_rows) with ordinality t(e, o);
  end if;
  -- new: totals
  if q ? 'totals' then
    if jsonb_typeof(q->'totals') <> 'array' or jsonb_array_length(q->'totals') > 10 then perform private.erp_invalid('bad_query'); end if;
    v_totals := '{}'::jsonb;
    for x in select e from jsonb_array_elements(q->'totals') e loop
      select * into v_f from public.erp_fields f where f.table_id = p_table and f.id::text = x #>> '{}' and f.active
         and f.type in ('number', 'money', 'percent', 'duration', 'rating');
      if not found then perform private.erp_invalid('bad_query'); end if;
      if v_f.type = 'money' and v_f.config ? 'currency_field_id' then
        execute format('select coalesce(jsonb_object_agg(k, s), ''{}''::jsonb) from (select coalesce(r.cells -> %L ->> ''c'', '''') k, '
          || 'sum((r.cells ->> %L)::numeric) s %s and jsonb_typeof(r.cells -> %L) = ''number'' group by 1) g',
          v_f.config->>'currency_field_id', v_f.id::text, v_base, v_f.id::text) into v_t;
      else
        execute format('select coalesce(jsonb_object_agg('''', s), ''{}''::jsonb) from (select sum((r.cells ->> %L)::numeric) s '
          || '%s and jsonb_typeof(r.cells -> %L) = ''number'' having count(*) > 0) g',
          v_f.id::text, v_base, v_f.id::text) into v_t;
      end if;
      v_totals := v_totals || jsonb_build_object(v_f.id::text, v_t);
    end loop;
  end if;
  -- new: group counts
  if q ? 'group' and jsonb_typeof(q->'group') <> 'null' then
    select * into v_f from public.erp_fields f where f.table_id = p_table and f.id::text = q->>'group'
       and (f.type in ('single_select', 'checkbox', 'province', 'city')
            or (f.type = 'person' and coalesce(f.config->>'multiple', 'false') <> 'true'));
    if not found then perform private.erp_invalid('bad_query'); end if;
    execute format('select coalesce(jsonb_agg(jsonb_build_object(''v'', g.v, ''n'', g.n)), ''[]''::jsonb) from '
      || '(select nullif(nullif(r.cells ->> %L, ''''), ''false'') v, count(*) n %s group by 1) g', v_f.id::text, v_base) into v_groups;
  end if;
  return jsonb_build_object('rows', v_rows, 'total', v_total,
    'people', private.erp_people_of(p_table, v_rows) || private.erp_people_computed(p_table, v_comp))
    || case when v_totals is null then '{}'::jsonb else jsonb_build_object('totals', v_totals) end
    || case when v_groups is null then '{}'::jsonb else jsonb_build_object('groups', v_groups) end;
end; $$;

-- ================================================================ automations: + last_run, recent runs
create function private.erp_automation_last_run(p_id uuid) returns timestamptz
language sql stable security definer set search_path to '' as $$
  select nullif(greatest(coalesce((select max(c.at) from public.erp_changes c where c.automation_id = p_id), '-infinity'),
                         coalesce((select max(r.at) from public.erp_automation_runs r where r.automation_id = p_id), '-infinity')),
                '-infinity'::timestamptz);
$$;
revoke all on function private.erp_automation_last_run(uuid) from public, anon, authenticated;

create or replace function public.app_erp_automations(p_table uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_co uuid := private.erp_company();
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  perform 1 from public.erp_tables t where t.id = p_table and t.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  return coalesce((select jsonb_agg(private.erp_automation_json(a.id)
                                    || jsonb_build_object('last_run', private.erp_automation_last_run(a.id))
                                    order by a.position, a.created_at, a.id)
                     from public.erp_automations a where a.table_id = p_table and a.company_id = v_co), '[]'::jsonb);
end; $$;

-- The five newest runs of one rule: [{at, source: {id, table_id, title} | null, rows: [{id, table_id, title}]}].
-- Create rules: the rows made (erp_automation_runs); other rules: the rows changed (erp_changes).
create function public.app_erp_automation_runs(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_co uuid := private.erp_company(); v_a public.erp_automations;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_a from public.erp_automations a where a.id = p_id and a.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_a.kind = 'create' then
    return coalesce((select jsonb_agg(jsonb_build_object('at', g.at,
        'source', jsonb_build_object('id', g.source_row, 'table_id', v_a.table_id, 'title', private.erp_row_title(g.source_row)),
        'rows', g.rows) order by g.at desc)
      from (select r.at, r.source_row, jsonb_agg(jsonb_build_object('id', r.created_row, 'table_id', r.target_table_id,
                     'title', private.erp_row_title(r.created_row)) order by r.created_row) as rows
              from public.erp_automation_runs r where r.automation_id = p_id and r.company_id = v_co
             group by r.at, r.source_row order by r.at desc limit 5) g), '[]'::jsonb);
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('at', g.at, 'source', null, 'rows', g.rows) order by g.at desc)
    from (select c.at, jsonb_agg(distinct jsonb_build_object('id', c.row_id, 'table_id', c.table_id,
                   'title', private.erp_row_title(c.row_id))) as rows
            from public.erp_changes c where c.automation_id = p_id and c.company_id = v_co and c.entity = 'row' and c.row_id is not null
           group by c.at order by c.at desc limit 5) g), '[]'::jsonb);
end; $$;
revoke all on function public.app_erp_automation_runs(uuid) from public, anon;
grant execute on function public.app_erp_automation_runs(uuid) to authenticated;

-- ================================================================ work: + created by me, + quick filter, + tab counts
-- The caller's unfinished rows in tables they may see: assigned to them, or (p_created) added by them by hand.
create function private.erp_work_items(p_uid uuid, p_created boolean)
returns table(id uuid, table_id uuid, p jsonb, auto_no bigint, no text, updated_at timestamptz, is_new boolean,
              field_id text, due_date date, state text)
language sql stable security definer set search_path to '' as $$
  with mine as materialized (
    select r.id, r.table_id, r.cells, r.updated_at, r.auto_no,
           (a.seen_at is null and a.assigned_by is distinct from a.user_id) as is_new
      from public.erp_assignments a join public.erp_rows r on r.id = a.row_id
     where not p_created and a.user_id = p_uid and a.company_id = private.erp_company() and r.deleted_at is null
    union all
    select r.id, r.table_id, r.cells, r.updated_at, r.auto_no, false
      from public.erp_rows r
     where p_created and r.created_by = p_uid and r.automation_id is null and r.company_id = private.erp_company()
       and r.deleted_at is null
  ), visible as materialized (
    select t.id, t.work, t.primary_field_id, nf.id as number_id, nf.type as number_type
      from (select distinct m.table_id from mine m) m
      join public.erp_tables t on t.id = m.table_id
      join public.erp_modules mo on mo.id = t.module_id
      left join public.erp_fields nf on nf.id::text = t.work->>'number' and nf.table_id = t.id
     where t.company_id = private.erp_company() and t.retired_at is null and mo.retired_at is null and private.erp_can(t.id, 'view')
  )
  select r.id, r.table_id, r.cells->t.primary_field_id::text as p, r.auto_no,
         case when t.number_id is null or t.number_type = 'auto_number' then r.auto_no::text
              else nullif(btrim(r.cells->>t.number_id::text), '') end as no,
         r.updated_at, r.is_new, d.field_id, d.due_date, d.state
    from mine r join visible t on t.id = r.table_id
    left join lateral (
      select reminder->>'field_id' as field_id, day.due_date, day.state
        from jsonb_array_elements(t.work->'reminders') reminder
        cross join lateral (select (r.cells->>(reminder->>'field_id'))::date as dt) dates
        cross join lateral (select dt as due_date,
           private.erp_due_state(dt, (reminder->>'days')::numeric::int, (now() at time zone 'Asia/Tehran')::date) as state) day
       where day.state is not null order by day.due_date, field_id limit 1
    ) d on true
   where (t.work #> '{finished,options}' ? (r.cells->>(t.work #>> '{finished,field_id}'))) is not true;
$$;
revoke all on function private.erp_work_items(uuid, boolean) from public, anon, authenticated;

drop function public.app_erp_work(integer, integer);
create function public.app_erp_work(p_offset integer default 0, p_limit integer default 20,
  p_only text default null, p_created boolean default false) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare v_uid uuid := auth.uid(); v_result jsonb;
begin
  if not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit not between 1 and 100
     or (p_only is not null and p_only not in ('overdue', 'due_soon', 'new')) or p_created is null then
    perform private.erp_invalid('bad_value'); end if;
  with items as materialized (select * from private.erp_work_items(v_uid, p_created)),
  page as (
    select i.*, row_number() over (order by case i.state when 'overdue' then 1 when 'due_soon' then 2 else 3 end,
      i.is_new desc, i.updated_at desc, i.id) as n
      from items i
     where p_only is null or (p_only = 'new' and i.is_new) or i.state = p_only
     order by n offset p_offset limit p_limit
  )
  select jsonb_build_object(
    'totals', (select jsonb_build_object('all',count(*),'new',count(*) filter (where is_new),
      'overdue',count(*) filter (where state = 'overdue'),'due_soon',count(*) filter (where state = 'due_soon')) from items),
    'tabs', jsonb_build_object(
      'assigned', case when p_created then (select count(*) from private.erp_work_items(v_uid, false)) else (select count(*) from items) end,
      'created', case when p_created then (select count(*) from items) else (select count(*) from private.erp_work_items(v_uid, true)) end),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'table_id', q.table_id,
      'title', private.erp_row_title(q.id), 'p', q.p, 'auto_no', q.auto_no, 'no', q.no, 'new', q.is_new,
      'due', case when q.state is not null then jsonb_build_object(
        'field_id', q.field_id, 'date', q.due_date, 'state', q.state) end) order by q.n) from page q), '[]'::jsonb))
  into v_result;
  return v_result;
end; $$;
revoke all on function public.app_erp_work(integer, integer, text, boolean) from public, anon;
grant execute on function public.app_erp_work(integer, integer, text, boolean) to authenticated;

-- ================================================================ update-form row picker: + created, + assigned
-- Each row the caller may update says whether they added it by hand or are assigned to it (the picker's tags).
create or replace function public.app_erp_form_rows(p_form uuid, p_search text DEFAULT ''::text, p_offset integer DEFAULT 0, p_limit integer DEFAULT 20) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_forms; v_t public.erp_tables; v_key text; v_pk text; v_all boolean;
  v_rows jsonb; v_total int;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_forms f where f.id = p_form and f.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can_build() and not (v_f.active and private.erp_can_form(v_f.id)) then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if v_f.kind <> 'update' or char_length(coalesce(p_search, '')) > 200 or p_offset is null or p_offset < 0
     or p_limit is null or p_limit not between 1 and 50 then
    perform private.erp_invalid('bad_value'); end if;
  select * into v_t from public.erp_tables t where t.id = v_f.table_id;
  v_pk := v_t.primary_field_id::text;
  v_key := private.erp_name_key(coalesce(p_search, ''));
  v_all := private.erp_can(v_f.table_id, 'edit');
  with m as (
    select r.id, r.cells -> v_pk as p, r.auto_no, r.updated_at,
           (r.created_by = auth.uid() and r.automation_id is null) as created
      from public.erp_rows r
     where r.table_id = v_f.table_id and r.company_id = v_co and r.deleted_at is null
       and (v_all or private.erp_row_mine(r.id, auth.uid()))
       and (v_key = '' or strpos(private.erp_name_key(coalesce(r.cells ->> v_pk, '')), v_key) > 0
            or strpos(coalesce(r.auto_no::text, ''), v_key) > 0))
  select (select count(*) from m),
         coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'p', q.p, 'auto_no', q.auto_no, 'updated_at', q.updated_at,
                                                      'created', q.created, 'assigned', private.erp_is_assigned(q.id, auth.uid()))
                                    order by q.updated_at desc, q.id)
                     from (select * from m order by updated_at desc, id offset p_offset limit p_limit) q), '[]'::jsonb)
    into v_total, v_rows;
  return jsonb_build_object('rows', v_rows, 'total', v_total);
end; $$;
