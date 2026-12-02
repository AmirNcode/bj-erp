-- ERP tables engine (FR-102), plan Task 1: schema, catalog key `erp`, access helpers and the builder
-- functions (modules, tables, fields, access, currencies). Spec: docs/specs/2026-12-01-erp-tables-core-design.md
-- §5, §5.1, §6, §7.2, A1, A3, A4, A5, A8. Plan: docs/plans/2026-12-01-erp-tables-core.md, Task 1.
-- New tables only (no client grants, RLS on, no policies); the one shared change is the catalog key.

-- ================================================================ catalog: erp (41 keys)
create or replace function private.permission_keys() returns setof text
    language sql immutable
    set search_path to ''
    as $$
  select unnest(array['people','people_create','reset_employee_password','role_manager','role_assign',
    'personal_info','personal_info_own','clearance','departments','leave_balances','leave_accrual',
    'annual_leave_borrow','special_leave','leave_requests','calendar','reports','approval_steps','approval_delegate',
    'work_settings','holidays','finance','finance_forms','travel_booking',
    'edit_leave_daily','edit_leave_hourly','edit_errand_daily','edit_errand_hourly','edit_requests_own',
    'sales','sales_prices','sales_bonds','sales_decide','sales_reports','sales_settings','sales_fields','sales_fields_io',
    'project_items','sales_customers','sales_customers_import','sales_activity','erp']);
$$;

create or replace function private.permission_allows(p_key text, p_level text) returns boolean
    language sql immutable
    set search_path to ''
    as $$
  select case
    when p_key in ('people_create','reset_employee_password','role_manager','role_assign','leave_accrual',
      'personal_info_own','annual_leave_borrow','special_leave','approval_delegate','travel_booking',
      'edit_leave_daily','edit_leave_hourly','edit_errand_daily','edit_errand_hourly',
      'edit_requests_own','sales_decide','sales_settings','sales_fields','sales_fields_io',
      'sales_customers','sales_customers_import') then p_level = 'edit'
    when p_key in ('calendar','reports','finance','finance_forms','sales_reports','sales_activity','erp') then p_level = 'read'
    when p_key in ('people','personal_info','clearance','departments','leave_balances',
      'leave_requests','approval_steps','work_settings','holidays',
      'sales','sales_prices','sales_bonds','project_items') then p_level in ('read','edit')
    else false end;
$$;

-- ================================================================ tables
create table public.erp_modules (
  id uuid primary key,
  company_id uuid not null references public.companies(id),
  name_fa text not null check (char_length(name_fa) between 1 and 80),
  name_en text check (name_en is null or char_length(name_en) between 1 and 80),
  position int not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  retired_at timestamptz
);

create table public.erp_tables (
  id uuid primary key,
  company_id uuid not null references public.companies(id),
  module_id uuid not null references public.erp_modules(id),
  name_fa text not null check (char_length(name_fa) between 1 and 80),
  name_en text check (name_en is null or char_length(name_en) between 1 and 80),
  primary_field_id uuid,
  position int not null default 0,
  schema_version int not null default 1,
  auto_seq bigint not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  retired_at timestamptz
);
create index erp_tables_module_idx on public.erp_tables (module_id);

create table public.erp_fields (
  id uuid primary key,
  company_id uuid not null references public.companies(id),
  table_id uuid not null references public.erp_tables(id),
  type text not null check (type in ('text','long_text','number','money','currency','date',
    'single_select','multi_select','checkbox','person','auto_number')),
  name_fa text not null check (char_length(name_fa) between 1 and 80),
  name_en text check (name_en is null or char_length(name_en) between 1 and 80),
  config jsonb not null default '{}' check (jsonb_typeof(config) = 'object'),
  position int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index erp_fields_table_idx on public.erp_fields (table_id, position);

create table public.erp_rows (
  id uuid primary key,
  company_id uuid not null references public.companies(id),
  table_id uuid not null references public.erp_tables(id),
  cells jsonb not null default '{}' check (jsonb_typeof(cells) = 'object'),
  version int not null default 1,
  auto_no bigint,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  deleted_by uuid
);
create index erp_rows_table_live_idx on public.erp_rows (table_id) where deleted_at is null;

create table public.erp_table_access (
  table_id uuid not null references public.erp_tables(id) on delete cascade,
  role_id uuid not null references public.roles(id) on delete cascade,
  level text not null check (level in ('view','edit')),
  primary key (table_id, role_id)
);

create table public.erp_currencies (
  id uuid primary key,
  company_id uuid not null references public.companies(id),
  iso_code text not null check (iso_code ~ '^[A-Z]{3}$'),
  name_fa text not null check (char_length(name_fa) between 1 and 80),
  name_en text check (name_en is null or char_length(name_en) between 1 and 80),
  symbol text check (symbol is null or char_length(symbol) between 1 and 10),
  decimals int not null check (decimals between 0 and 4),
  general_rate numeric check (general_rate is null or (general_rate > 0 and general_rate < 1e15)),
  rate_updated_at timestamptz,
  rate_updated_by uuid,
  active boolean not null default true,
  position int not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table public.erp_grid_prefs (
  user_id uuid not null,
  table_id uuid not null references public.erp_tables(id) on delete cascade,
  prefs jsonb not null default '{}' check (jsonb_typeof(prefs) = 'object'),
  updated_at timestamptz not null default now(),
  primary key (user_id, table_id)
);

create table public.erp_changes (
  seq bigserial primary key,
  id uuid not null unique,
  company_id uuid not null,
  actor uuid,
  at timestamptz not null default now(),
  client_op uuid,
  entity text not null check (entity in ('module','table','field','row','currency','access')),
  entity_id uuid not null,
  table_id uuid,
  row_id uuid,
  field_id uuid,
  op text not null check (op in ('create','update','retire','restore','delete','type')),
  row_version int,
  old jsonb,
  new jsonb
);
create index erp_changes_row_field_idx on public.erp_changes (row_id, field_id, seq);
create index erp_changes_company_seq_idx on public.erp_changes (company_id, seq);
create index erp_changes_table_entity_idx on public.erp_changes (table_id, entity, field_id, seq);

create table public.erp_ops (
  company_id uuid not null,
  client_op uuid not null,
  fn text not null,
  result jsonb,
  at timestamptz not null default now(),
  primary key (company_id, client_op)
);

alter table public.erp_modules enable row level security;
alter table public.erp_tables enable row level security;
alter table public.erp_fields enable row level security;
alter table public.erp_rows enable row level security;
alter table public.erp_table_access enable row level security;
alter table public.erp_currencies enable row level security;
alter table public.erp_grid_prefs enable row level security;
alter table public.erp_changes enable row level security;
alter table public.erp_ops enable row level security;
revoke all on public.erp_modules, public.erp_tables, public.erp_fields, public.erp_rows,
  public.erp_table_access, public.erp_currencies, public.erp_grid_prefs, public.erp_changes,
  public.erp_ops from public, anon, authenticated;
revoke all on sequence public.erp_changes_seq_seq from public, anon, authenticated;

-- ================================================================ helpers
create function private.erp_name_key(p text) returns text
    language sql immutable
    set search_path to ''
    as $$
  select lower(regexp_replace(btrim(translate(coalesce(p, ''), 'يك' || chr(8204), 'یک')), '\s+', ' ', 'g'));
$$;

create function private.erp_company() returns uuid
    language sql stable security definer
    set search_path to ''
    as $$
  select private.caller_company();
$$;

create function private.erp_can_build() returns boolean
    language sql stable security definer
    set search_path to ''
    as $$
  select coalesce(private.is_admin(auth.uid()), false);
$$;

create function private.erp_can(p_table uuid, p_level text) returns boolean
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_uid uuid := auth.uid(); v_co uuid; v_retired timestamptz;
begin
  if v_uid is null or p_level not in ('view','edit') then return false; end if;
  v_co := private.erp_company();
  if v_co is null then return false; end if;
  select t.retired_at into v_retired from public.erp_tables t where t.id = p_table and t.company_id = v_co;
  if not found then return false; end if;
  if private.erp_can_build() then return true; end if;
  if private.is_test_account(v_uid) or v_retired is not null then return false; end if;
  return private.has_perm(v_uid, 'erp', 'read')
    and exists (select 1 from public.erp_table_access a
                  join public.user_roles ur on ur.role_id = a.role_id
                 where a.table_id = p_table and ur.user_id = v_uid
                   and (a.level = 'edit' or p_level = 'view'));
end; $$;

create function private.erp_invalid(p_reason text, p_field uuid default null, p_count int default null,
    p_names text[] default null) returns void
    language plpgsql
    set search_path to ''
    as $$
begin
  raise exception 'erp: invalid input' using errcode = '22023',
    detail = jsonb_strip_nulls(jsonb_build_object('reason', p_reason, 'field_id', p_field,
      'count', p_count, 'names', to_jsonb(p_names)))::text;
end; $$;

create function private.erp_log(p_entity text, p_entity_id uuid, p_table uuid, p_row uuid, p_field uuid,
    p_op text, p_row_version int, p_old jsonb, p_new jsonb, p_client_op uuid) returns void
    language sql security definer
    set search_path to ''
    as $$
  insert into public.erp_changes(id, company_id, actor, client_op, entity, entity_id, table_id, row_id, field_id,
      op, row_version, old, new)
  values (gen_random_uuid(), private.erp_company(), auth.uid(), p_client_op, p_entity, p_entity_id, p_table,
      p_row, p_field, p_op, p_row_version, p_old, p_new);
$$;

create function private.erp_changes_append_only() returns trigger
    language plpgsql
    set search_path to ''
    as $$
begin
  raise exception 'erp: log is append-only' using errcode = '42501';
end; $$;
create trigger erp_changes_no_update before update or delete on public.erp_changes
  for each row execute function private.erp_changes_append_only();
create trigger erp_changes_no_truncate before truncate on public.erp_changes
  for each statement execute function private.erp_changes_append_only();

create function private.erp_op_get(p_client_op uuid) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select o.result from public.erp_ops o
   where p_client_op is not null and o.company_id = private.erp_company() and o.client_op = p_client_op;
$$;

create function private.erp_op_put(p_client_op uuid, p_fn text, p_result jsonb) returns void
    language sql security definer
    set search_path to ''
    as $$
  insert into public.erp_ops(company_id, client_op, fn, result)
  select private.erp_company(), p_client_op, p_fn, p_result where p_client_op is not null
  on conflict do nothing;
$$;

-- JSON shapes (lib/erp/types.ts)
create function private.erp_module_json(p_id uuid) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select jsonb_build_object('id', m.id, 'name_fa', m.name_fa, 'name_en', m.name_en, 'position', m.position,
    'retired', m.retired_at is not null) from public.erp_modules m where m.id = p_id;
$$;

create function private.erp_table_json(p_id uuid) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select jsonb_build_object('id', t.id, 'module_id', t.module_id, 'name_fa', t.name_fa, 'name_en', t.name_en,
    'position', t.position, 'retired', t.retired_at is not null, 'access', 'edit',
    'primary_field_id', t.primary_field_id, 'schema_version', t.schema_version)
    from public.erp_tables t where t.id = p_id;
$$;

create function private.erp_field_json(p_id uuid) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select jsonb_build_object('id', f.id, 'table_id', f.table_id, 'type', f.type, 'name_fa', f.name_fa,
    'name_en', f.name_en, 'config', f.config, 'position', f.position, 'active', f.active)
    from public.erp_fields f where f.id = p_id;
$$;

create function private.erp_currency_used(p_id uuid) returns boolean
    language sql stable security definer
    set search_path to ''
    as $$
  select exists (select 1 from public.erp_rows r
    where r.deleted_at is null
      and exists (select 1 from jsonb_each(r.cells) e where e.value @> jsonb_build_object('c', p_id::text)));
$$;

create function private.erp_currency_json(p_id uuid) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select jsonb_build_object('id', c.id, 'iso_code', c.iso_code, 'name_fa', c.name_fa, 'name_en', c.name_en,
    'symbol', c.symbol, 'decimals', c.decimals, 'general_rate', trim_scale(c.general_rate)::text,
    'rate_updated_at', c.rate_updated_at, 'rate_updated_by_name', pr.full_name, 'active', c.active,
    'position', c.position, 'used', private.erp_currency_used(c.id))
    from public.erp_currencies c left join public.profiles pr on pr.id = c.rate_updated_by
   where c.id = p_id;
$$;

-- Validates and normalizes a field's config. p_in = the config sent (null = keep p_old).
create function private.erp_field_config(p_type text, p_in jsonb, p_old jsonb, p_table uuid, p_self uuid)
    returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare
  v_src jsonb := coalesce(p_in, p_old, '{}'::jsonb);
  v_dec numeric; v_cur uuid; v_show jsonb;
  v_opts jsonb[] := '{}'; v_old jsonb; e jsonb; v_id text; v_fa text; v_en text; v_color text; v_act jsonb;
  v_ids text[] := '{}'; v_fas text[] := '{}'; v_ens text[] := '{}'; v_n int := 0; v_i int := 0;
begin
  if p_type in ('number','money') then
    if v_src ? 'decimals' and jsonb_typeof(v_src->'decimals') <> 'number' then
      perform private.erp_invalid('bad_value', p_self); end if;
    v_dec := coalesce((v_src->>'decimals')::numeric, 0);
    if v_dec <> trunc(v_dec) or v_dec < 0 or v_dec > 4 then perform private.erp_invalid('bad_value', p_self); end if;
    if p_type = 'number' then return jsonb_build_object('decimals', v_dec::int); end if;
    if jsonb_typeof(v_src->'currency_field_id') is distinct from 'string' then
      perform private.erp_invalid('bad_value', p_self); end if;
    v_cur := (v_src->>'currency_field_id')::uuid;
    if not exists (select 1 from public.erp_fields f where f.id = v_cur and f.table_id = p_table
                      and f.type = 'currency' and f.active) then
      perform private.erp_invalid('bad_value', p_self); end if;
    v_show := coalesce(v_src->'show_rial', 'false'::jsonb);
    if jsonb_typeof(v_show) <> 'boolean' then perform private.erp_invalid('bad_value', p_self); end if;
    return jsonb_build_object('decimals', v_dec::int, 'currency_field_id', v_cur, 'show_rial', v_show);
  elsif p_type in ('single_select','multi_select') then
    if v_src ? 'options' and jsonb_typeof(v_src->'options') <> 'array' then
      perform private.erp_invalid('bad_option', p_self); end if;
    if jsonb_array_length(coalesce(v_src->'options', '[]'::jsonb)) > 500 then
      perform private.erp_invalid('too_many_options', p_self, jsonb_array_length(v_src->'options')); end if;
    for e in select x from jsonb_array_elements(coalesce(v_src->'options', '[]'::jsonb)) x loop
      v_i := v_i + 1;
      if jsonb_typeof(e) <> 'object' then perform private.erp_invalid('bad_option', p_self); end if;
      v_id := coalesce(nullif(e->>'id', ''), substr(md5(random()::text || clock_timestamp()::text || v_i), 1, 8));
      if v_id !~ '^[A-Za-z0-9_-]{1,40}$' or v_id = any(v_ids) then perform private.erp_invalid('bad_option', p_self); end if;
      v_fa := btrim(coalesce(e->>'name_fa', ''));
      v_en := nullif(btrim(coalesce(e->>'name_en', '')), '');
      if char_length(v_fa) not between 1 and 80 or char_length(coalesce(v_en, '')) > 80 then
        perform private.erp_invalid('bad_option', p_self); end if;
      if private.erp_name_key(v_fa) = any(v_fas) or (v_en is not null and private.erp_name_key(v_en) = any(v_ens)) then
        perform private.erp_invalid('bad_option', p_self); end if;
      v_color := coalesce(e->>'color', 'gray');
      if v_color not in ('gray','blue','green','yellow','orange','red','purple') then
        perform private.erp_invalid('bad_option', p_self); end if;
      v_act := coalesce(e->'active', 'true'::jsonb);
      if jsonb_typeof(v_act) <> 'boolean' then perform private.erp_invalid('bad_option', p_self); end if;
      v_ids := v_ids || v_id; v_fas := v_fas || private.erp_name_key(v_fa);
      if v_en is not null then v_ens := v_ens || private.erp_name_key(v_en); end if;
      v_opts := v_opts || jsonb_build_object('id', v_id, 'name_fa', v_fa, 'name_en', v_en, 'color', v_color, 'active', v_act);
    end loop;
    -- Options left out of the list stay (retired): cells may still hold their ids.
    for v_old in select x from jsonb_array_elements(coalesce(p_old->'options', '[]'::jsonb)) x loop
      if not (v_old->>'id' = any(v_ids)) then
        v_opts := v_opts || (v_old || '{"active": false}'::jsonb);
        v_ids := v_ids || (v_old->>'id');
      end if;
    end loop;
    if coalesce(array_length(v_opts, 1), 0) > 500 then
      perform private.erp_invalid('too_many_options', p_self, array_length(v_opts, 1)); end if;
    return jsonb_build_object('options', to_jsonb(v_opts));
  end if;
  return '{}'::jsonb;
end; $$;

-- ================================================================ modules
create function public.app_erp_save_module(p jsonb) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_id uuid; v_old public.erp_modules; v_exists boolean;
  v_fa text; v_en text; v_pos int; v_oldj jsonb; v_new jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
    select * into v_old from public.erp_modules where id = v_id for update;
    v_exists := found;
    if v_exists and v_old.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_fa := case when p ? 'name_fa' then btrim(coalesce(p->>'name_fa', '')) else coalesce(v_old.name_fa, '') end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    if char_length(v_fa) = 0 then perform private.erp_invalid('name_required'); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80 then perform private.erp_invalid('too_long'); end if;
    v_pos := case when nullif(p->>'position', '') is not null then (p->>'position')::int
                  when v_exists then v_old.position
                  else (select coalesce(max(position), -1) + 1 from public.erp_modules where company_id = v_co) end;
    if v_exists then
      v_oldj := private.erp_module_json(v_id);
      update public.erp_modules set name_fa = v_fa, name_en = v_en, position = v_pos, updated_at = now(),
        updated_by = auth.uid() where id = v_id;
    else
      insert into public.erp_modules(id, company_id, name_fa, name_en, position, created_by, updated_by)
        values (v_id, v_co, v_fa, v_en, v_pos, auth.uid(), auth.uid());
    end if;
    v_new := private.erp_module_json(v_id);
    if v_new is distinct from v_oldj then
      perform private.erp_log('module', v_id, null, null, null, case when v_exists then 'update' else 'create' end,
        null, v_oldj, v_new, v_op);
    end if;
    perform private.erp_op_put(v_op, 'save_module', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

create function public.app_erp_retire_module(p_id uuid, p_retired boolean) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_m public.erp_modules; v_oldj jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_m from public.erp_modules where id = p_id and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if (v_m.retired_at is not null) = coalesce(p_retired, false) then return; end if;
  v_oldj := private.erp_module_json(p_id);
  update public.erp_modules set retired_at = case when p_retired then now() end, updated_at = now(),
    updated_by = auth.uid() where id = p_id;
  perform private.erp_log('module', p_id, null, null, null, case when p_retired then 'retire' else 'restore' end,
    null, v_oldj, private.erp_module_json(p_id), null);
end; $$;

-- ================================================================ tables
create function public.app_erp_save_table(p jsonb) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_id uuid; v_old public.erp_tables; v_exists boolean;
  v_mid uuid; v_mod public.erp_modules; v_fa text; v_en text; v_pos int; v_oldj jsonb; v_new jsonb; v_fid uuid;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
    select * into v_old from public.erp_tables where id = v_id;
    v_exists := found;
    if v_exists and v_old.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_mid := coalesce(nullif(p->>'module_id', '')::uuid, v_old.module_id);
    select * into v_mod from public.erp_modules where id = v_mid and company_id = v_co for share;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if v_mod.retired_at is not null and (not v_exists or v_old.module_id <> v_mid) then
      perform private.erp_invalid('retired'); end if;
    if v_exists then
      select * into v_old from public.erp_tables where id = v_id for update;
    end if;
    v_fa := case when p ? 'name_fa' then btrim(coalesce(p->>'name_fa', '')) else coalesce(v_old.name_fa, '') end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    if char_length(v_fa) = 0 then perform private.erp_invalid('name_required'); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80 then perform private.erp_invalid('too_long'); end if;
    v_pos := case when nullif(p->>'position', '') is not null then (p->>'position')::int
                  when v_exists then v_old.position
                  else (select coalesce(max(position), -1) + 1 from public.erp_tables where module_id = v_mid) end;
    if v_exists then
      v_oldj := private.erp_table_json(v_id);
      update public.erp_tables set module_id = v_mid, name_fa = v_fa, name_en = v_en, position = v_pos,
        updated_at = now(), updated_by = auth.uid() where id = v_id;
      v_new := private.erp_table_json(v_id);
      if v_new is distinct from v_oldj then
        perform private.erp_log('table', v_id, v_id, null, null, 'update', null, v_oldj, v_new, v_op);
      end if;
    else
      insert into public.erp_tables(id, company_id, module_id, name_fa, name_en, position, created_by, updated_by)
        values (v_id, v_co, v_mid, v_fa, v_en, v_pos, auth.uid(), auth.uid());
      v_fid := gen_random_uuid();
      insert into public.erp_fields(id, company_id, table_id, type, name_fa, name_en, config, position, created_by, updated_by)
        values (v_fid, v_co, v_id, 'text', 'نام', 'Name', '{}', 0, auth.uid(), auth.uid());
      update public.erp_tables set primary_field_id = v_fid where id = v_id;
      v_new := private.erp_table_json(v_id);
      perform private.erp_log('table', v_id, v_id, null, null, 'create', null, null, v_new, v_op);
      perform private.erp_log('field', v_fid, v_id, null, v_fid, 'create', 1, null, private.erp_field_json(v_fid), v_op);
    end if;
    perform private.erp_op_put(v_op, 'save_table', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

create function public.app_erp_retire_table(p_id uuid, p_retired boolean) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_t public.erp_tables; v_oldj jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_t from public.erp_tables where id = p_id and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if (v_t.retired_at is not null) = coalesce(p_retired, false) then return; end if;
  v_oldj := private.erp_table_json(p_id);
  update public.erp_tables set retired_at = case when p_retired then now() end, updated_at = now(),
    updated_by = auth.uid() where id = p_id;
  perform private.erp_log('table', p_id, p_id, null, null, case when p_retired then 'retire' else 'restore' end,
    null, v_oldj, private.erp_table_json(p_id), null);
end; $$;

-- ================================================================ fields
create function public.app_erp_save_field(p jsonb) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_table uuid; v_tbl public.erp_tables; v_id uuid;
  v_old public.erp_fields; v_exists boolean; v_type text; v_fa text; v_en text; v_cfg jsonb; v_active boolean;
  v_kfa text; v_ken text; v_ver int; v_back bigint; v_oldj jsonb; v_new jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_table := nullif(p->>'table_id', '')::uuid;
    select * into v_tbl from public.erp_tables where id = v_table and company_id = v_co for update;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if v_tbl.retired_at is not null then perform private.erp_invalid('retired'); end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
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
      if v_type is null or v_type not in ('text','long_text','number','money','currency','date','single_select',
          'multi_select','checkbox','person','auto_number') then perform private.erp_invalid('bad_value'); end if;
    end if;
    v_fa := case when p ? 'name_fa' then btrim(coalesce(p->>'name_fa', '')) else coalesce(v_old.name_fa, '') end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    if char_length(v_fa) = 0 then perform private.erp_invalid('name_required', v_id); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80 then perform private.erp_invalid('too_long', v_id); end if;
    v_active := case when v_exists then v_old.active else true end;
    if v_active then
      v_kfa := private.erp_name_key(v_fa); v_ken := nullif(private.erp_name_key(v_en), '');
      if exists (select 1 from public.erp_fields f
                  where f.table_id = v_table and f.active and f.id <> v_id
                    and (private.erp_name_key(f.name_fa) in (v_kfa, v_ken)
                         or private.erp_name_key(f.name_en) in (v_kfa, v_ken))) then
        perform private.erp_invalid('name_taken', v_id); end if;
    end if;
    if p ? 'config' and jsonb_typeof(p->'config') not in ('object', 'null') then
      perform private.erp_invalid('bad_value', v_id); end if;
    v_cfg := private.erp_field_config(v_type, case when jsonb_typeof(p->'config') = 'object' then p->'config' end,
      case when v_exists then v_old.config end, v_table, v_id);
    if not v_exists then
      if (select count(*) from public.erp_fields where table_id = v_table) >= 200 then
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
        update public.erp_rows r set auto_no = n.rn from n where r.id = n.id;
        get diagnostics v_back = row_count;
        update public.erp_tables set auto_seq = v_back where id = v_table;
      end if;
    else
      v_oldj := private.erp_field_json(v_id);
      update public.erp_fields set name_fa = v_fa, name_en = v_en, config = v_cfg, updated_at = now(),
        updated_by = auth.uid() where id = v_id;
    end if;
    update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
      where id = v_table returning schema_version into v_ver;
    v_new := private.erp_field_json(v_id);
    perform private.erp_log('field', v_id, v_table, null, v_id, case when v_exists then 'update' else 'create' end, v_ver,
      v_oldj, case when v_back is not null then v_new || jsonb_build_object('backfilled', v_back) else v_new end, v_op);
    perform private.erp_op_put(v_op, 'save_field', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

create function public.app_erp_move_field(p_field uuid, p_to int) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_table uuid; v_ids uuid[]; v_n int; v_from int; v_ver int; v_to int;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select table_id into v_table from public.erp_fields where id = p_field and company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  perform 1 from public.erp_tables where id = v_table for update;
  select array_agg(id order by position, created_at, id) into v_ids from public.erp_fields where table_id = v_table;
  v_n := array_length(v_ids, 1);
  v_from := array_position(v_ids, p_field) - 1;
  v_to := greatest(0, least(coalesce(p_to, 0), v_n - 1));
  v_ids := array_remove(v_ids, p_field);
  v_ids := v_ids[1:v_to] || p_field || v_ids[v_to + 1:v_n - 1];
  update public.erp_fields f set position = o.ord - 1
    from unnest(v_ids) with ordinality o(fid, ord) where f.id = o.fid and f.position <> o.ord - 1;
  update public.erp_fields set updated_at = now(), updated_by = auth.uid() where id = p_field;
  update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
    where id = v_table returning schema_version into v_ver;
  perform private.erp_log('field', p_field, v_table, null, p_field, 'update', v_ver,
    jsonb_build_object('position', v_from), jsonb_build_object('position', v_to), null);
end; $$;

create function public.app_erp_retire_field(p_id uuid, p_active boolean) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_table uuid; v_f public.erp_fields; v_t public.erp_tables; v_names text[];
  v_ver int; v_oldj jsonb; v_cur uuid;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select table_id into v_table from public.erp_fields where id = p_id and company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  select * into v_t from public.erp_tables where id = v_table for update;
  select * into v_f from public.erp_fields where id = p_id;
  p_active := coalesce(p_active, false);
  if v_f.active = p_active then return; end if;
  if not p_active then
    if v_t.primary_field_id = p_id then perform private.erp_invalid('primary_retire', p_id); end if;
    if v_f.type = 'currency' then
      select array_agg(m.name_fa order by m.position, m.id) into v_names from public.erp_fields m
       where m.table_id = v_table and m.type = 'money' and m.active and m.config->>'currency_field_id' = p_id::text;
      if v_names is not null then perform private.erp_invalid('currency_in_use', p_id, array_length(v_names, 1), v_names); end if;
    end if;
  else
    if exists (select 1 from public.erp_fields f where f.table_id = v_table and f.active and f.id <> p_id
                and (private.erp_name_key(f.name_fa) in (private.erp_name_key(v_f.name_fa), nullif(private.erp_name_key(v_f.name_en), ''))
                     or private.erp_name_key(f.name_en) in (private.erp_name_key(v_f.name_fa), nullif(private.erp_name_key(v_f.name_en), '')))) then
      perform private.erp_invalid('name_taken', p_id); end if;
    if v_f.type = 'money' then
      v_cur := (v_f.config->>'currency_field_id')::uuid;
      if not exists (select 1 from public.erp_fields c where c.id = v_cur and c.table_id = v_table
                        and c.type = 'currency' and c.active) then
        perform private.erp_invalid('bad_value', p_id); end if;
    end if;
  end if;
  v_oldj := private.erp_field_json(p_id);
  update public.erp_fields set active = p_active, updated_at = now(), updated_by = auth.uid() where id = p_id;
  update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
    where id = v_table returning schema_version into v_ver;
  perform private.erp_log('field', p_id, v_table, null, p_id, case when p_active then 'restore' else 'retire' end, v_ver,
    v_oldj, private.erp_field_json(p_id), null);
end; $$;

create function public.app_erp_set_primary(p_table uuid, p_field uuid) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_t public.erp_tables; v_f public.erp_fields; v_ver int; v_old uuid;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_t from public.erp_tables where id = p_table and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  select * into v_f from public.erp_fields where id = p_field and table_id = p_table and active;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_f.type not in ('text','number','date','auto_number') then perform private.erp_invalid('primary_type', p_field); end if;
  v_old := v_t.primary_field_id;
  if v_old is not distinct from p_field then return; end if;
  update public.erp_tables set primary_field_id = p_field, schema_version = schema_version + 1,
    updated_at = now(), updated_by = auth.uid() where id = p_table returning schema_version into v_ver;
  perform private.erp_log('table', p_table, p_table, null, null, 'update', v_ver,
    jsonb_build_object('primary_field_id', v_old), jsonb_build_object('primary_field_id', p_field), null);
end; $$;

-- ================================================================ access
create function public.app_erp_set_access(p_table uuid, p_rows jsonb) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_old jsonb; v_new jsonb; r jsonb; v_role uuid; v_seen uuid[] := '{}';
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  perform 1 from public.erp_tables where id = p_table and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then perform private.erp_invalid('bad_value'); end if;
  begin
    for r in select x from jsonb_array_elements(p_rows) x loop
      if jsonb_typeof(r) <> 'object' or r->>'level' not in ('view','edit') then perform private.erp_invalid('bad_value'); end if;
      v_role := (r->>'role_id')::uuid;
      if v_role = any(v_seen) or not exists (select 1 from public.roles where id = v_role and company_id = v_co) then
        perform private.erp_invalid('bad_value'); end if;
      v_seen := v_seen || v_role;
    end loop;
    select coalesce(jsonb_agg(jsonb_build_object('role_id', role_id, 'level', level) order by role_id), '[]')
      into v_old from public.erp_table_access where table_id = p_table;
    delete from public.erp_table_access where table_id = p_table and not (role_id = any(v_seen));
    insert into public.erp_table_access(table_id, role_id, level)
      select p_table, (x->>'role_id')::uuid, x->>'level' from jsonb_array_elements(p_rows) x
      on conflict (table_id, role_id) do update set level = excluded.level;
    select coalesce(jsonb_agg(jsonb_build_object('role_id', role_id, 'level', level) order by role_id), '[]')
      into v_new from public.erp_table_access where table_id = p_table;
    if v_new is distinct from v_old then
      perform private.erp_log('access', p_table, p_table, null, null, 'update', null, v_old, v_new, null);
    end if;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

-- ================================================================ currencies
create function public.app_erp_save_currency(p jsonb) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_id uuid; v_old public.erp_currencies; v_exists boolean;
  v_iso text; v_fa text; v_en text; v_sym text; v_dec int; v_rate numeric; v_pos int; v_oldj jsonb; v_new jsonb;
  v_rate_changed boolean;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
    select * into v_old from public.erp_currencies where id = v_id for update;
    v_exists := found;
    if v_exists and v_old.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_iso := case when p ? 'iso_code' then p->>'iso_code' else v_old.iso_code end;
    if v_iso is null or v_iso !~ '^[A-Z]{3}$' then perform private.erp_invalid('bad_value'); end if;
    if v_exists and v_iso <> v_old.iso_code and private.erp_currency_used(v_id) then
      perform private.erp_invalid('iso_locked'); end if;
    v_fa := case when p ? 'name_fa' then btrim(coalesce(p->>'name_fa', '')) else coalesce(v_old.name_fa, '') end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    v_sym := case when p ? 'symbol' then nullif(btrim(coalesce(p->>'symbol', '')), '') else v_old.symbol end;
    if char_length(v_fa) = 0 then perform private.erp_invalid('name_required'); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80 or char_length(coalesce(v_sym, '')) > 10 then
      perform private.erp_invalid('too_long'); end if;
    if p ? 'decimals' and jsonb_typeof(p->'decimals') is distinct from 'number' then perform private.erp_invalid('bad_value'); end if;
    if not (p ? 'decimals') and not v_exists then perform private.erp_invalid('bad_value'); end if;
    if p ? 'decimals' then
      if (p->>'decimals')::numeric <> trunc((p->>'decimals')::numeric) then perform private.erp_invalid('bad_value'); end if;
      v_dec := (p->>'decimals')::int;
    else v_dec := v_old.decimals; end if;
    if v_dec not between 0 and 4 then perform private.erp_invalid('bad_value'); end if;
    if p ? 'general_rate' then
      v_rate := nullif(btrim(coalesce(p->>'general_rate', '')), '')::numeric;
    else v_rate := v_old.general_rate; end if;
    if v_rate is not null and not (v_rate > 0 and v_rate < 1e15) then perform private.erp_invalid('bad_value'); end if;
    v_pos := case when nullif(p->>'position', '') is not null then (p->>'position')::int
                  when v_exists then v_old.position
                  else (select coalesce(max(position), -1) + 1 from public.erp_currencies where company_id = v_co) end;
    v_rate_changed := v_rate is distinct from v_old.general_rate;
    if v_exists then
      v_oldj := private.erp_currency_json(v_id);
      update public.erp_currencies set iso_code = v_iso, name_fa = v_fa, name_en = v_en, symbol = v_sym,
        decimals = v_dec, general_rate = v_rate, position = v_pos,
        rate_updated_at = case when v_rate_changed then now() else rate_updated_at end,
        rate_updated_by = case when v_rate_changed then auth.uid() else rate_updated_by end,
        updated_at = now(), updated_by = auth.uid() where id = v_id;
    else
      insert into public.erp_currencies(id, company_id, iso_code, name_fa, name_en, symbol, decimals, general_rate,
          rate_updated_at, rate_updated_by, position, created_by, updated_by)
        values (v_id, v_co, v_iso, v_fa, v_en, v_sym, v_dec, v_rate,
          case when v_rate is not null then now() end, case when v_rate is not null then auth.uid() end,
          v_pos, auth.uid(), auth.uid());
    end if;
    v_new := private.erp_currency_json(v_id);
    if v_new is distinct from v_oldj then
      perform private.erp_log('currency', v_id, null, null, null, case when v_exists then 'update' else 'create' end,
        null, v_oldj, v_new, v_op);
    end if;
    perform private.erp_op_put(v_op, 'save_currency', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

create function public.app_erp_retire_currency(p_id uuid, p_active boolean) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_c public.erp_currencies; v_oldj jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_c from public.erp_currencies where id = p_id and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_c.active = coalesce(p_active, false) then return; end if;
  v_oldj := private.erp_currency_json(p_id);
  update public.erp_currencies set active = p_active, updated_at = now(), updated_by = auth.uid() where id = p_id;
  perform private.erp_log('currency', p_id, null, null, null, case when p_active then 'restore' else 'retire' end,
    null, v_oldj, private.erp_currency_json(p_id), null);
end; $$;

-- ================================================================ grants
revoke all on function private.erp_name_key(text), private.erp_company(), private.erp_can_build(),
  private.erp_can(uuid, text), private.erp_invalid(text, uuid, int, text[]),
  private.erp_log(text, uuid, uuid, uuid, uuid, text, int, jsonb, jsonb, uuid),
  private.erp_changes_append_only(), private.erp_op_get(uuid), private.erp_op_put(uuid, text, jsonb),
  private.erp_module_json(uuid), private.erp_table_json(uuid), private.erp_field_json(uuid),
  private.erp_currency_used(uuid), private.erp_currency_json(uuid),
  private.erp_field_config(text, jsonb, jsonb, uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.app_erp_save_module(jsonb), public.app_erp_retire_module(uuid, boolean),
  public.app_erp_save_table(jsonb), public.app_erp_retire_table(uuid, boolean),
  public.app_erp_save_field(jsonb), public.app_erp_move_field(uuid, int),
  public.app_erp_retire_field(uuid, boolean), public.app_erp_set_primary(uuid, uuid),
  public.app_erp_set_access(uuid, jsonb), public.app_erp_save_currency(jsonb),
  public.app_erp_retire_currency(uuid, boolean) from public, anon;
grant execute on function public.app_erp_save_module(jsonb), public.app_erp_retire_module(uuid, boolean),
  public.app_erp_save_table(jsonb), public.app_erp_retire_table(uuid, boolean),
  public.app_erp_save_field(jsonb), public.app_erp_move_field(uuid, int),
  public.app_erp_retire_field(uuid, boolean), public.app_erp_set_primary(uuid, uuid),
  public.app_erp_set_access(uuid, jsonb), public.app_erp_save_currency(jsonb),
  public.app_erp_retire_currency(uuid, boolean) to authenticated;
