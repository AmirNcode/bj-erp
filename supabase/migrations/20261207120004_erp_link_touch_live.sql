-- ERP links (FR-102 b): narrow erp_link_touch further (security review 2026-12-07).
-- A "removed" id that is not a current edge, or a deleted row, no longer gets row-locked.
create or replace function private.erp_link_touch(p_field public.erp_fields, p_row uuid, p_val jsonb)
returns uuid[]
language plpgsql stable security definer
set search_path to ''
as $$
declare
  v_cur uuid[] := private.erp_link_side(p_field, p_row);
  v_add uuid[];
  v_rem uuid[];
  v_co uuid := private.erp_company();
  v_target uuid := (p_field.config->>'target_table_id')::uuid;
begin
  if jsonb_typeof(p_val) = 'object' then
    v_add := private.erp_uuids(p_val->'added');
    v_rem := private.erp_uuids(p_val->'removed');
    if coalesce(array_length(v_add, 1), 0) + coalesce(array_length(v_rem, 1), 0) > 1000 then
      perform private.erp_invalid('too_many_links', p_field.id); end if;
    v_add := array(select x from unnest(v_add) x where x <> all(v_cur));
    v_rem := array(select x from unnest(v_rem) x where x = any(v_cur));
  else
    v_add := case when jsonb_typeof(p_val) = 'array' then private.erp_uuids(p_val) else '{}'::uuid[] end;
    if coalesce(array_length(v_add, 1), 0) > 1000 then
      perform private.erp_invalid('too_many_links', p_field.id); end if;
    v_rem := array(select x from unnest(v_cur) x where x <> all(v_add));
    v_add := array(select x from unnest(v_add) x where x <> all(v_cur));
  end if;
  return array(select r.id from public.erp_rows r
                where r.company_id = v_co and r.table_id = v_target
                  and ((r.id = any(v_add) and r.deleted_at is null) or r.id = any(v_rem)));
end; $$;

revoke all on function private.erp_link_touch(public.erp_fields, uuid, jsonb) from public, anon, authenticated;
