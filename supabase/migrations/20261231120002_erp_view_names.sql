-- ERP view names are optional (FR-107 part C). Spec: docs/specs/2026-12-31-erp-rates-form-rules-view-names-design.md §6.
-- The page names an unnamed view after its type ("Grouped", "Grouped 2"); nothing made up is stored.
-- On the wire a missing English name is '': tabs of the previous app call name_en.localeCompare().
alter table public.erp_views alter column name_en drop not null;
alter table public.erp_views drop constraint erp_views_name_en_check;
alter table public.erp_views add constraint erp_views_name_en_check
  check (name_en is null or char_length(btrim(name_en)) between 1 and 80);

CREATE OR REPLACE FUNCTION private.erp_view_json(v public.erp_views) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select jsonb_build_object('id', v.id, 'table_id', v.table_id, 'shared', v.owner is null, 'name_en', coalesce(v.name_en, ''),
    'name_fa', v.name_fa, 'config', private.erp_prefs_clean(v.table_id, v.config), 'position', v.position,
    'updated_at', v.updated_at);
$$;

CREATE OR REPLACE FUNCTION public.app_erp_save_view(p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_old public.erp_views; v_new public.erp_views; v_table uuid;
  v_shared boolean; v_en text; v_fa text; v_cfg jsonb; v_pos int;
begin
  if v_co is null or jsonb_typeof(p) is distinct from 'object' then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p ? 'id' and jsonb_typeof(p->'id') <> 'null' then
    select * into v_old from public.erp_views v where v.id::text = p->>'id' and v.company_id = v_co
     for update;  -- a layout save must not write back a name another tab has just cleared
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
  v_en := nullif(btrim(case when p ? 'name_en' then p->>'name_en' else v_old.name_en end), '');
  v_fa := nullif(btrim(coalesce(p->>'name_fa', case when p ? 'name_fa' then '' else v_old.name_fa end, '')), '');
  if char_length(coalesce(v_en, '')) > 80 or char_length(coalesce(v_fa, '')) > 80 then perform private.erp_invalid('too_long'); end if;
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
