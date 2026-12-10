-- FR-102 (a) Core — fixes from the branch security review (2026-12-02).
-- 1. private.erp_currency_used scanned every company's rows with jsonb_each on each bootstrap:
--    now only this company's rows, only through its currency fields.
-- 2. private.erp_can_build: a test account is never a builder (test- roles beat every role;
--    erp_can / erp_reader call it first, so they inherit the rule).
-- 3. Caps: app_erp_delete_rows at most 500 ids (bad_value); app_erp_save_grid_prefs `hidden`
--    at most 200 distinct ids (bad_query). Bodies otherwise as in 20261201100001 / 100002.

create or replace function private.erp_currency_used(p_id uuid) returns boolean
    language sql stable security definer
    set search_path to ''
    as $$
  select exists (
    select 1
      from public.erp_currencies c
      join public.erp_fields f on f.company_id = c.company_id and f.type = 'currency'
      join public.erp_rows r on r.table_id = f.table_id and r.company_id = c.company_id and r.deleted_at is null
     where c.id = p_id
       and r.cells -> (f.id::text) ->> 'c' = p_id::text);
$$;

create or replace function private.erp_can_build() returns boolean
    language sql stable security definer
    set search_path to ''
    as $$
  select auth.uid() is not null
     and not coalesce(private.is_test_account(auth.uid()), false)
     and coalesce(private.is_admin(auth.uid()), false);
$$;

CREATE OR REPLACE FUNCTION public.app_erp_delete_rows(p_ids uuid[], p_client_op uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_co uuid := private.erp_company(); v_ids uuid[]; v_found int; v_tables int; v_table uuid; v_tbl public.erp_tables;
  v_res jsonb; v_live int; v_id uuid; v_ver int;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select coalesce(array_agg(distinct x), '{}') into v_ids from unnest(p_ids) as u(x) where x is not null;
  if coalesce(array_length(v_ids, 1), 0) = 0 then return 0; end if;
  if array_length(v_ids, 1) > 500 then perform private.erp_invalid('bad_value'); end if;
  select count(*), count(distinct r.table_id), min(r.table_id::text)::uuid into v_found, v_tables, v_table
    from public.erp_rows r where r.id = any(v_ids) and r.company_id = v_co;
  if v_found < array_length(v_ids, 1) then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_tables <> 1 or not private.erp_can(v_table, 'edit') then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_tbl from public.erp_tables where id = v_table for share;
  v_res := private.erp_op_get(p_client_op);
  if v_res is not null then return (v_res #>> '{}')::int; end if;
  if v_tbl.retired_at is not null
     or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
    perform private.erp_invalid('retired'); end if;
  perform 1 from (select r.id from public.erp_rows r where r.id = any(v_ids) order by r.id for update) l;
  select count(*) into v_live from public.erp_rows r where r.id = any(v_ids) and r.deleted_at is null;
  if v_live < array_length(v_ids, 1) then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  for v_id in select x from unnest(v_ids) as u(x) order by x loop
    update public.erp_rows set deleted_at = now(), deleted_by = auth.uid(), version = version + 1,
      updated_at = now(), updated_by = auth.uid() where id = v_id returning version into v_ver;
    perform private.erp_log('row', v_id, v_table, v_id, null, 'delete', v_ver, null, null, p_client_op);
  end loop;
  perform private.erp_op_put(p_client_op, 'delete_rows', to_jsonb(array_length(v_ids, 1)));
  return array_length(v_ids, 1);
end; $function$;

CREATE OR REPLACE FUNCTION public.app_erp_save_grid_prefs(p_table uuid, p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_h jsonb; v_w jsonb; k text; v_n numeric; v_ok int; v_clean jsonb;
begin
  if not private.erp_can(p_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_query'); end if;
  perform private.erp_query_check(p_table, coalesce(p->'sort', '[]'::jsonb),
    coalesce(p->'filter', '{"mode":"and","conds":[]}'::jsonb));
  v_h := coalesce(p->'hidden', '[]'::jsonb);
  if jsonb_typeof(v_h) <> 'array' or jsonb_array_length(v_h) > 200
     or jsonb_array_length(v_h) <> (select count(distinct x) from jsonb_array_elements(v_h) x) then
    perform private.erp_invalid('bad_query'); end if;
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
end; $function$;
