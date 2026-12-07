-- ERP links (FR-102 b): security fix for 20261207120001.
-- erp_link_touch returned every id a client sent, and save_row / create_row lock those rows FOR UPDATE
-- before erp_link_set validates them: a caller could lock rows of other tables (or other companies).
-- Now: requests over 1 000 ids are refused before any lock (too_many_links), and only rows of the
-- caller's company in the link's target table are returned (current edges always qualify).
create or replace function private.erp_link_touch(p_field public.erp_fields, p_row uuid, p_val jsonb)
returns uuid[]
language plpgsql stable security definer
set search_path to ''
as $$
declare
  v_cur uuid[] := private.erp_link_side(p_field, p_row);
  v_req uuid[];
  v_out uuid[];
  v_co uuid := private.erp_company();
  v_target uuid := (p_field.config->>'target_table_id')::uuid;
begin
  if jsonb_typeof(p_val) = 'object' then
    v_req := private.erp_uuids(p_val->'added') || private.erp_uuids(p_val->'removed');
    if coalesce(array_length(v_req, 1), 0) > 1000 then
      perform private.erp_invalid('too_many_links', p_field.id); end if;
    v_out := array(select distinct x from unnest(v_req) x);
  else
    v_req := case when jsonb_typeof(p_val) = 'array' then private.erp_uuids(p_val) else '{}'::uuid[] end;
    if coalesce(array_length(v_req, 1), 0) > 1000 then
      perform private.erp_invalid('too_many_links', p_field.id); end if;
    v_out := array(select x from unnest(v_cur) x where x <> all(v_req)
                   union select x from unnest(v_req) x where x <> all(v_cur));
  end if;
  return array(select r.id from public.erp_rows r
                where r.id = any(v_out) and r.company_id = v_co and r.table_id = v_target);
end; $$;

revoke all on function private.erp_link_touch(public.erp_fields, uuid, jsonb) from public, anon, authenticated;
