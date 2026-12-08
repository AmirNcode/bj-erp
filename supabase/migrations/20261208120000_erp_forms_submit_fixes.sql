-- ERP forms (FR-102 g) review fixes to app_erp_submit_form (2026-12-08):
-- 1. A client_op replay returns the saved result before the form checks, so a lost-response retry after the
--    form changed (or a field was retired) gets its result back instead of a conflict (and no duplicate row).
-- 2. "Rows that are mine" is checked again after erp_row_save holds the row lock (an unassign committed between
--    the first check and the lock is seen). Form holders can't change assignment fields, so the recheck is exact.
-- 3. Spec G8: a key of a field that is in the form but retired is skipped (dropped from the cells), not bad_value.
create or replace function public.app_erp_submit_form(p_form uuid, p_form_version integer, p_schema_version integer, p_cells jsonb,
    p_row uuid default null, p_base_version integer default null, p_client_op uuid default null) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_forms; v_t public.erp_tables; v_key text; v_fid uuid; v_fld public.erp_fields;
  v_out jsonb; v_id uuid; v_miss text[]; v_edit boolean; v_cells jsonb;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_forms f where f.id = p_form and f.company_id = v_co for share;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can(v_f.table_id, 'form') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  select * into v_t from public.erp_tables t where t.id = v_f.table_id;
  if not v_f.active or v_t.retired_at is not null
     or exists (select 1 from public.erp_modules m where m.id = v_t.module_id and m.retired_at is not null) then
    perform private.erp_invalid('retired'); end if;
  if p_form_version is distinct from v_f.version then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"form","conflicts":[]}'; end if;
  if jsonb_typeof(p_cells) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  v_edit := private.erp_can(v_f.table_id, 'edit');
  v_cells := p_cells;
  for v_key in select k.key from jsonb_each(p_cells) k loop
    begin v_fid := v_key::uuid;
    exception when invalid_text_representation then perform private.erp_invalid('bad_value'); end;
    if not exists (select 1 from jsonb_array_elements(v_f.items) e where e ->> 't' = 'field' and e ->> 'field_id' = v_key) then
      perform private.erp_invalid('bad_value', v_fid); end if;
    select * into v_fld from public.erp_fields x where x.id = v_fid and x.table_id = v_f.table_id;
    if not found or v_fld.type in ('lookup', 'rollup', 'auto_number') then
      perform private.erp_invalid('bad_value', v_fid); end if;
    if not v_fld.active then v_cells := v_cells - v_key; continue; end if;
    if not v_edit and coalesce(v_fld.config ->> 'assign', '') = 'true' then
      raise exception 'erp: forbidden' using errcode = '42501', detail = jsonb_build_object('field_id', v_fid)::text; end if;
  end loop;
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
  v_miss := private.erp_form_missing(v_f, v_id);
  if v_miss is not null then perform private.erp_invalid('required', null, null, v_miss); end if;
  perform set_config('erp.form_id', '', true);
  return v_out;
end; $$;
