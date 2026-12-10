-- ERP tables engine (FR-102 b) Task 1: link pairs, lookup / rollup config, retire and type-change rules.
-- Spec docs/specs/2026-12-07-erp-links-design.md §4, §5, §6.1. Forward-only; redefines (with every current
-- behaviour kept) private.erp_cell, private.erp_field_config, private.erp_query_field, public.app_erp_save_field,
-- public.app_erp_retire_field, public.app_erp_change_type.

-- ================================================================ field types
alter table public.erp_fields drop constraint erp_fields_type_check,
  add constraint erp_fields_type_check check (type in ('text','long_text','number','money','currency','date',
    'single_select','multi_select','checkbox','person','auto_number','link','lookup','rollup'));

-- ================================================================ edges
-- field_id is always the OWNER side's field (config.owner = true); from_row lives in that field's table.
create table public.erp_links (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  field_id uuid not null references public.erp_fields(id),
  from_row uuid not null references public.erp_rows(id),
  to_row uuid not null references public.erp_rows(id),
  position int not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  deleted_at timestamptz,
  deleted_by uuid,
  check (from_row <> to_row)
);
create unique index erp_links_edge_uidx on public.erp_links (field_id, from_row, to_row) where deleted_at is null;
create index erp_links_from_idx on public.erp_links (field_id, from_row, position) where deleted_at is null;
create index erp_links_to_idx on public.erp_links (field_id, to_row) where deleted_at is null;
create index erp_links_to_row_idx on public.erp_links (to_row) where deleted_at is null;
create index erp_links_from_row_idx on public.erp_links (from_row) where deleted_at is null;
alter table public.erp_links enable row level security;
revoke all on public.erp_links from public, anon, authenticated;

-- ================================================================ helpers
-- Locks erp_tables rows of the caller's company in ONE uuid order (a table in both lists is locked for update).
create function private.erp_lock_tables(p_update uuid[], p_share uuid[]) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
declare v_id uuid; v_co uuid := private.erp_company();
begin
  for v_id in select s.x from (select unnest(coalesce(p_update, '{}'::uuid[])) as x
                               union select unnest(coalesce(p_share, '{}'::uuid[]))) s
               where s.x is not null order by s.x loop
    if v_id = any(coalesce(p_update, '{}'::uuid[])) then
      perform 1 from public.erp_tables t where t.id = v_id and t.company_id = v_co for update;
    else
      perform 1 from public.erp_tables t where t.id = v_id and t.company_id = v_co for share;
    end if;
  end loop;
end; $$;

-- "<table fa> › <field fa>" of every ACTIVE lookup / rollup that reads one of the fields (as its link, its
-- target field or a condition field); null when none.
create function private.erp_field_users(p_ids uuid[]) returns text[]
    language sql stable security definer
    set search_path to ''
    as $$
  with ids as (select coalesce(array_agg(v.fid::text), '{}'::text[]) as a from unnest(p_ids) as v(fid)),
  hits as (
    select t.name_fa || ' › ' || f.name_fa as nm, f.id
      from public.erp_fields f join public.erp_tables t on t.id = f.table_id, ids
     where f.company_id = private.erp_company() and f.active and f.type in ('lookup', 'rollup')
       and (f.config->>'link_field_id' = any(ids.a) or f.config->>'target_field_id' = any(ids.a)
            or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                               then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                        where c->>'field' = any(ids.a))))
  select array_agg(h.nm order by h.nm collate "C", h.id) from hits h;
$$;

revoke all on function private.erp_lock_tables(uuid[], uuid[]), private.erp_field_users(uuid[])
  from public, anon, authenticated;

-- Link / lookup / rollup fields take no sort or filter yet (the reads task re-opens link filters).
create or replace function private.erp_query_field(p_table uuid, p_val jsonb) returns public.erp_fields
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_id uuid; v_f public.erp_fields;
begin
  if jsonb_typeof(p_val) is distinct from 'string' then perform private.erp_invalid('bad_query'); end if;
  begin v_id := (p_val #>> '{}')::uuid;
  exception when invalid_text_representation then perform private.erp_invalid('bad_query'); end;
  select * into v_f from public.erp_fields f where f.id = v_id and f.table_id = p_table and f.active;
  if not found or v_f.type in ('link', 'lookup', 'rollup') then perform private.erp_invalid('bad_query'); end if;
  return v_f;
end; $$;


create or replace function private.erp_cell(p_field public.erp_fields, p_value jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_co uuid := private.erp_company(); v_t text := jsonb_typeof(p_value); v_s text; v_n numeric; v_dec int;
  v_d date; v_c uuid; v_r jsonb; v_out jsonb; e jsonb; v_id text; v_ids text[] := '{}'; v_p uuid;
begin
  if not p_field.active then perform private.erp_invalid('retired', p_field.id); end if;
  if p_field.type in ('link', 'lookup', 'rollup') then perform private.erp_invalid('bad_value', p_field.id); end if;
  if p_field.type = 'auto_number' then perform private.erp_invalid('bad_value', p_field.id); end if;
  if p_value is null or v_t = 'null' then return null; end if;

  if p_field.type in ('text', 'long_text') then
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

  elsif p_field.type = 'person' then
    if v_t <> 'string' then perform private.erp_invalid('bad_value', p_field.id); end if;
    begin v_p := (p_value #>> '{}')::uuid;
    exception when invalid_text_representation then perform private.erp_invalid('bad_person', p_field.id); end;
    if not exists (select 1 from public.profiles pr where pr.id = v_p and pr.company_id = v_co and pr.active)
       or private.is_test_account(v_p) then
      perform private.erp_invalid('bad_person', p_field.id); end if;
    return to_jsonb(v_p);
  end if;
  perform private.erp_invalid('bad_value', p_field.id);
  return null;
end; $function$

;

create or replace function private.erp_field_config(p_type text, p_in jsonb, p_old jsonb, p_table uuid, p_self uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_src jsonb := coalesce(p_in, p_old, '{}'::jsonb);
  v_dec numeric; v_cur uuid; v_show jsonb;
  v_opts jsonb[] := '{}'; v_old jsonb; e jsonb; v_id text; v_fa text; v_en text; v_color text; v_act jsonb;
  v_ids text[] := '{}'; v_fas text[] := '{}'; v_ens text[] := '{}'; v_n int := 0; v_i int := 0;
  v_lf public.erp_fields; v_tf public.erp_fields; v_cf public.erp_fields; v_tt uuid; v_fn text; v_cond jsonb; v_conds jsonb;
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

  elsif p_type = 'link' then
    -- a pair is built by app_erp_save_field itself; an edit may only change "several rows"
    if p_old is null then perform private.erp_invalid('bad_value', p_self); end if;
    if p_in is not null then
      foreach v_id in array array['target_table_id', 'reverse_field_id', 'owner'] loop
        if p_in ? v_id and p_in->v_id is distinct from p_old->v_id then perform private.erp_invalid('link_target', p_self); end if;
      end loop;
    end if;
    v_show := coalesce(p_in->'multiple', p_old->'multiple');
    if jsonb_typeof(v_show) is distinct from 'boolean' then perform private.erp_invalid('bad_value', p_self); end if;
    return jsonb_build_object('target_table_id', p_old->'target_table_id', 'reverse_field_id', p_old->'reverse_field_id',
      'multiple', v_show, 'owner', p_old->'owner');

  elsif p_type in ('lookup', 'rollup') then
    if jsonb_typeof(v_src->'link_field_id') is distinct from 'string'
       or lower(v_src->>'link_field_id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      perform private.erp_invalid('bad_value', p_self); end if;
    select * into v_lf from public.erp_fields f
     where f.id = (v_src->>'link_field_id')::uuid and f.table_id = p_table and f.type = 'link' and f.active;
    if not found then perform private.erp_invalid('link_target', p_self); end if;
    v_tt := (v_lf.config->>'target_table_id')::uuid;
    if p_type = 'rollup' then
      if jsonb_typeof(v_src->'fn') is distinct from 'string'
         or v_src->>'fn' not in ('count', 'count_filled', 'sum', 'avg', 'min', 'max') then
        perform private.erp_invalid('bad_value', p_self); end if;
      v_fn := v_src->>'fn';
    end if;
    if v_fn = 'count' then
      if v_src ? 'target_field_id' and jsonb_typeof(v_src->'target_field_id') <> 'null' then
        perform private.erp_invalid('bad_value', p_self); end if;
    else
      if jsonb_typeof(v_src->'target_field_id') is distinct from 'string'
         or lower(v_src->>'target_field_id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        perform private.erp_invalid('bad_value', p_self); end if;
      -- an active field of the link's target table, of an (a) type (no chains, C7)
      select * into v_tf from public.erp_fields f
       where f.id = (v_src->>'target_field_id')::uuid and f.table_id = v_tt and f.active
         and f.type in ('text','long_text','number','money','currency','date','single_select','multi_select',
                        'checkbox','person','auto_number');
      if not found then perform private.erp_invalid('link_target', p_self); end if;
      if (v_fn = 'sum' and v_tf.type not in ('number', 'money')) or (v_fn = 'avg' and v_tf.type <> 'number')
         or (v_fn in ('min', 'max') and v_tf.type not in ('number', 'date', 'auto_number')) then
        perform private.erp_invalid('link_target', p_self); end if;
    end if;
    if p_type = 'lookup' then
      return jsonb_build_object('link_field_id', v_lf.id, 'target_field_id', v_tf.id);
    end if;
    if v_src ? 'decimals' and jsonb_typeof(v_src->'decimals') <> 'null' then
      if jsonb_typeof(v_src->'decimals') <> 'number' then perform private.erp_invalid('bad_value', p_self); end if;
      v_dec := (v_src->>'decimals')::numeric;
      if v_dec <> trunc(v_dec) or v_dec < 0 or v_dec > 4 then perform private.erp_invalid('bad_value', p_self); end if;
    else
      v_dec := case when v_fn = 'avg' then 2
                    when v_fn in ('sum', 'min', 'max') and v_tf.type = 'number' then coalesce((v_tf.config->>'decimals')::int, 0)
                    else 0 end;
    end if;
    v_cond := v_src->'condition';
    if v_cond is not null and jsonb_typeof(v_cond) <> 'null' then
      if jsonb_typeof(v_cond) <> 'object' then perform private.erp_invalid('bad_query', p_self); end if;
      v_conds := coalesce(v_cond->'conds', '[]'::jsonb);
      if jsonb_typeof(v_conds) <> 'array' or jsonb_array_length(v_conds) > 10 then
        perform private.erp_invalid('bad_query', p_self); end if;
      for e in select x from jsonb_array_elements(v_conds) x loop
        if jsonb_typeof(e) <> 'object' or e->>'op' = 'me' then perform private.erp_invalid('bad_query', p_self); end if;
        -- must be an active (a)-type field of the target table (link-ish fields are refused by erp_query_field)
        v_cf := private.erp_query_field(v_tt, e->'field');
        if v_cf.type not in ('text','long_text','number','money','currency','date','single_select','multi_select',
                             'checkbox','person','auto_number') then
          perform private.erp_invalid('bad_query', p_self); end if;
      end loop;
      perform private.erp_query_where(v_tt, v_cond);
    else
      v_cond := null;
    end if;
    return jsonb_build_object('link_field_id', v_lf.id, 'fn', v_fn, 'decimals', v_dec::int)
      || case when v_tf.id is not null then jsonb_build_object('target_field_id', v_tf.id) else '{}'::jsonb end
      || case when v_cond is not null then jsonb_build_object('condition', v_cond) else '{}'::jsonb end;
  end if;
  return '{}'::jsonb;
end; $function$

;

-- ================================================================ app_erp_save_field
create or replace function public.app_erp_save_field(p jsonb) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_table uuid; v_tbl public.erp_tables; v_id uuid;
  v_old public.erp_fields; v_exists boolean; v_type text; v_fa text; v_en text; v_cfg jsonb; v_active boolean;
  v_kfa text; v_ken text; v_ver int; v_back bigint; v_oldj jsonb; v_new jsonb;
  v_peek public.erp_fields; v_other uuid; v_tgt public.erp_tables; v_rid uuid; v_rfa text; v_ren text; v_i int;
  v_rver int; v_n int; v_mult jsonb; v_lid text; v_rnew jsonb;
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
      if v_type is null or v_type not in ('text','long_text','number','money','currency','date','single_select',
          'multi_select','checkbox','person','auto_number','link','lookup','rollup') then
        perform private.erp_invalid('bad_value'); end if;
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
      if (select count(*) from public.erp_fields where table_id = v_table) >= 200
         or (select count(*) from public.erp_fields where table_id = v_other) >= 200 then
        perform private.erp_invalid('too_many_fields', v_id); end if;
      v_rid := coalesce(nullif(p->>'reverse_id', '')::uuid, gen_random_uuid());
      v_rfa := v_tbl.name_fa; v_ren := v_tbl.name_en; v_i := 1;
      loop
        exit when not exists (select 1 from public.erp_fields f
                               where f.table_id = v_other and f.active
                                 and (private.erp_name_key(f.name_fa) in (private.erp_name_key(v_rfa), nullif(private.erp_name_key(v_ren), ''))
                                      or private.erp_name_key(f.name_en) in (private.erp_name_key(v_rfa), nullif(private.erp_name_key(v_ren), ''))));
        v_i := v_i + 1;
        v_rfa := left(v_tbl.name_fa, 80 - char_length(' ' || v_i)) || ' ' || v_i;
        v_ren := case when v_tbl.name_en is null then null
                      else left(v_tbl.name_en, 80 - char_length(' ' || v_i)) || ' ' || v_i end;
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

    v_cfg := private.erp_field_config(v_type, case when jsonb_typeof(p->'config') = 'object' then p->'config' end,
      case when v_exists then v_old.config end, v_table, v_id);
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

-- ================================================================ app_erp_retire_field
create or replace function public.app_erp_retire_field(p_id uuid, p_active boolean) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_table uuid; v_f public.erp_fields; v_t public.erp_tables; v_names text[];
  v_ver int; v_oldj jsonb; v_cur uuid;
  v_peek public.erp_fields; v_other uuid; v_rid uuid; v_r public.erp_fields; v_rt public.erp_tables; v_rver int;
  v_roldj jsonb; v_need uuid[];
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_peek from public.erp_fields where id = p_id and company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  v_table := v_peek.table_id;
  if v_peek.type = 'link' then
    v_other := (v_peek.config->>'target_table_id')::uuid; v_rid := (v_peek.config->>'reverse_field_id')::uuid;
    perform private.erp_lock_tables(array[v_table, v_other], null);
  elsif v_peek.type in ('lookup', 'rollup') then
    select (l.config->>'target_table_id')::uuid into v_other from public.erp_fields l
     where l.id = (v_peek.config->>'link_field_id')::uuid;
    perform private.erp_lock_tables(array[v_table], array[v_other]);
  else
    perform private.erp_lock_tables(array[v_table], null);
  end if;
  select * into v_t from public.erp_tables where id = v_table;
  select * into v_f from public.erp_fields where id = p_id;
  p_active := coalesce(p_active, false);
  if v_f.active = p_active then return; end if;

  -- ---- a link pair retires / restores as one
  if v_f.type = 'link' then
    select * into v_r from public.erp_fields where id = v_rid;
    select * into v_rt from public.erp_tables where id = v_other;
    if not p_active then
      v_names := private.erp_field_users(array[p_id, v_rid]);
      if v_names is not null then perform private.erp_invalid('in_use', p_id, array_length(v_names, 1), v_names); end if;
    else
      if v_t.retired_at is not null or v_rt.retired_at is not null
         or exists (select 1 from public.erp_modules m where m.id in (v_t.module_id, v_rt.module_id) and m.retired_at is not null) then
        perform private.erp_invalid('retired', p_id); end if;
      if exists (select 1 from public.erp_fields f where f.table_id = v_table and f.active and f.id <> p_id
                  and (private.erp_name_key(f.name_fa) in (private.erp_name_key(v_f.name_fa), nullif(private.erp_name_key(v_f.name_en), ''))
                       or private.erp_name_key(f.name_en) in (private.erp_name_key(v_f.name_fa), nullif(private.erp_name_key(v_f.name_en), '')))) then
        perform private.erp_invalid('name_taken', p_id); end if;
      if exists (select 1 from public.erp_fields f where f.table_id = v_other and f.active and f.id <> v_rid
                  and (private.erp_name_key(f.name_fa) in (private.erp_name_key(v_r.name_fa), nullif(private.erp_name_key(v_r.name_en), ''))
                       or private.erp_name_key(f.name_en) in (private.erp_name_key(v_r.name_fa), nullif(private.erp_name_key(v_r.name_en), '')))) then
        perform private.erp_invalid('name_taken', v_rid); end if;
    end if;
    v_oldj := private.erp_field_json(p_id); v_roldj := private.erp_field_json(v_rid);
    update public.erp_fields set active = p_active, updated_at = now(), updated_by = auth.uid()
      where id in (p_id, v_rid);
    update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
      where id = v_table returning schema_version into v_ver;
    update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
      where id = v_other returning schema_version into v_rver;
    perform private.erp_log('field', p_id, v_table, null, p_id, case when p_active then 'restore' else 'retire' end, v_ver,
      v_oldj, private.erp_field_json(p_id), null);
    perform private.erp_log('field', v_rid, v_other, null, v_rid, case when p_active then 'restore' else 'retire' end, v_rver,
      v_roldj, private.erp_field_json(v_rid), null);
    return;
  end if;

  if not p_active then
    if v_t.primary_field_id = p_id then perform private.erp_invalid('primary_retire', p_id); end if;
    if v_f.type = 'currency' then
      select array_agg(m.name_fa order by m.position, m.id) into v_names from public.erp_fields m
       where m.table_id = v_table and m.type = 'money' and m.active and m.config->>'currency_field_id' = p_id::text;
      if v_names is not null then perform private.erp_invalid('currency_in_use', p_id, array_length(v_names, 1), v_names); end if;
    end if;
    v_names := private.erp_field_users(array[p_id]);
    if v_names is not null then perform private.erp_invalid('in_use', p_id, array_length(v_names, 1), v_names); end if;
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
    if v_f.type in ('lookup', 'rollup') then
      -- every field it reads must be active: its link (and that link's reverse), its target, its condition fields
      v_need := array[(v_f.config->>'link_field_id')::uuid, (v_f.config->>'target_field_id')::uuid];
      v_need := v_need || coalesce((select array_agg((l.config->>'reverse_field_id')::uuid) from public.erp_fields l
                                     where l.id = (v_f.config->>'link_field_id')::uuid), '{}'::uuid[]);
      v_need := v_need || coalesce((select array_agg((c->>'field')::uuid)
                                      from jsonb_array_elements(case when jsonb_typeof(v_f.config #> '{condition,conds}') = 'array'
                                                                     then v_f.config #> '{condition,conds}' else '[]'::jsonb end) c), '{}'::uuid[]);
      if exists (select 1 from public.erp_fields x where x.id = any(v_need) and not x.active) then
        perform private.erp_invalid('retired', p_id); end if;
    end if;
  end if;
  v_oldj := private.erp_field_json(p_id);
  update public.erp_fields set active = p_active, updated_at = now(), updated_by = auth.uid() where id = p_id;
  update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
    where id = v_table returning schema_version into v_ver;
  perform private.erp_log('field', p_id, v_table, null, p_id, case when p_active then 'restore' else 'retire' end, v_ver,
    v_oldj, private.erp_field_json(p_id), null);
end; $$;

create or replace function public.app_erp_change_type(p_field uuid, p_type text, p_config jsonb, p_dry_run boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_co uuid := private.erp_company(); v_f public.erp_fields; v_tbl public.erp_tables; v_ok boolean; v_cfg jsonb;
  v_in jsonb; v_dec int := 0; v_map jsonb := '{}'; v_opts jsonb := '[]'; v_n int := 0; v_s text; v_k text;
  r record; v_new jsonb; v_good int := 0; v_bad int := 0; v_fail jsonb := '[]'; v_changes jsonb := '[]'; e jsonb;
  v_ver int; v_rv int; v_fid text; v_names text[];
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
    -- links, lookups and rollups never change type, to or from (C5); a field a lookup / rollup reads keeps its type
    if v_f.type in ('link', 'lookup', 'rollup') or p_type in ('link', 'lookup', 'rollup') then
      perform private.erp_invalid('type_unsupported', p_field); end if;
    v_names := private.erp_field_users(array[p_field]);
    if v_names is not null then perform private.erp_invalid('in_use', p_field, array_length(v_names, 1), v_names); end if;
    if p_type is null or p_type not in ('text','long_text','number','money','currency','date','single_select',
        'multi_select','checkbox','person','auto_number') then perform private.erp_invalid('bad_value', p_field); end if;
    if p_config is not null and jsonb_typeof(p_config) not in ('object', 'null') then
      perform private.erp_invalid('bad_value', p_field); end if;
    v_in := case when jsonb_typeof(p_config) = 'object' then p_config end;
    v_fid := p_field::text;

    v_ok := case
      when v_f.type in ('currency', 'auto_number') or p_type in ('currency', 'auto_number') then false
      when p_type = v_f.type then false
      when p_type = 'text' then true
      when p_type in ('long_text', 'date') then v_f.type = 'text'
      when p_type = 'number' then v_f.type in ('text', 'money')
      when p_type = 'money' then v_f.type = 'number'
      when p_type = 'single_select' then v_f.type in ('text', 'multi_select')
      when p_type = 'multi_select' then v_f.type = 'single_select'
      else false end;
    if not v_ok then perform private.erp_invalid('type_unsupported', p_field); end if;
    if v_tbl.primary_field_id = p_field and p_type not in ('text', 'number', 'date') then
      perform private.erp_invalid('primary_type', p_field); end if;

    -- the new config
    if p_type in ('single_select', 'multi_select') and v_f.type in ('single_select', 'multi_select') then
      v_cfg := v_f.config;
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
    else
      v_cfg := private.erp_field_config(p_type, null, null, v_tbl.id, p_field);
    end if;
    if p_type = 'number' then v_dec := coalesce((v_cfg ->> 'decimals')::int, 0); end if;

    -- convert (rows locked in id order, after the table row)
    perform 1 from (select x.id from public.erp_rows x where x.table_id = v_tbl.id and x.deleted_at is null
                     order by x.id for update) l;
    for r in select x.id, x.cells -> v_fid as cell from public.erp_rows x
              where x.table_id = v_tbl.id and x.deleted_at is null and x.cells ? v_fid
              order by x.created_at, x.id loop
      v_new := private.erp_convert_cell(v_f.type, p_type, r.cell, v_f.config, v_dec, v_map);
      if v_new = 'null'::jsonb then
        v_bad := v_bad + 1;
        if v_bad <= 50 then v_fail := v_fail || jsonb_build_array(jsonb_build_object('row_id', r.id, 'value', r.cell)); end if;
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
      update public.erp_rows set cells = cells || jsonb_build_object(v_fid, e -> 'n'), version = version + 1,
        updated_at = now(), updated_by = auth.uid() where id = (e ->> 'id')::uuid returning version into v_rv;
      perform private.erp_log('row', (e ->> 'id')::uuid, v_tbl.id, (e ->> 'id')::uuid, p_field, 'update', v_rv,
        e -> 'o', e -> 'n', null);
    end loop;
    return private.erp_field_json(p_field);
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $function$

;
