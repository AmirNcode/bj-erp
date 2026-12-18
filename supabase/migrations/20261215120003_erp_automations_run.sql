-- FR-105. Run builder-defined rules inside the original save transaction.
-- The wrappers below are the only entry points. Internal writes never recurse.

create function private.erp_auto_rules(p_saves jsonb)
returns setof public.erp_automations language sql stable security definer set search_path to '' as $$
  select a.* from public.erp_automations a
   where a.active and a.company_id = private.erp_company()
     and exists (select 1 from jsonb_array_elements(p_saves) s
                  where a.table_id = (s->>'table_id')::uuid
                    and (s->'cells' ? (a.trigger->>'field_id') or s->'cells' ? (a.action->>'names_field_id')));
$$;

-- A separate statement after the locks sees the committed rule versions and old cells.
create function private.erp_auto_begin(p_saves jsonb, p_update uuid[] default '{}', p_share uuid[] default '{}')
returns jsonb language plpgsql volatile security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_rule_ids uuid[]; v_rules jsonb; v_old jsonb; v_sent jsonb;
  v_upd uuid[]; v_shr uuid[]; v_locked uuid[]; v_share_locked uuid[]; v_tid uuid; i int;
begin
  for i in 1..2 loop
    select array_agg(a.id), coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'version', a.version)), '[]')
      into v_rule_ids, v_rules from private.erp_auto_rules(p_saves) a;
    if i = 1 and v_rule_ids is null then return null; end if;

    v_upd := coalesce(p_update, '{}') || array(
      select (s->>'table_id')::uuid from jsonb_array_elements(p_saves) s
      union select (a.action->>'target_table_id')::uuid from public.erp_automations a
             where a.id = any(v_rule_ids) and a.kind = 'create');
    v_shr := coalesce(p_share, '{}') || array(
      select (f.config->>'target_table_id')::uuid from public.erp_fields f
       where f.type = 'link' and f.company_id = v_co and (
         exists (select 1 from jsonb_array_elements(p_saves) s where (s->>'table_id')::uuid = f.table_id
                  and s->'cells' ? f.id::text)
         or exists (select 1 from public.erp_automations a, jsonb_array_elements(a.action->'fills') fl
                     where a.id = any(v_rule_ids) and (fl->>'field_id')::uuid = f.id)));
    if i = 2 then
      if not (v_upd <@ v_locked and v_shr <@ v_share_locked) then
        raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
      end if;
      exit;
    end if;
    v_locked := v_upd;
    v_share_locked := v_upd || v_shr;
    for v_tid in select distinct x from unnest(v_share_locked) x order by x loop
      if v_tid = any(v_upd) then
        perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co for no key update;
      else
        perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co for share;
      end if;
    end loop;
  end loop;

  select jsonb_object_agg(s->>'row', r.cells), jsonb_object_agg(s->>'row', s->'cells')
    into v_old, v_sent from jsonb_array_elements(p_saves) s
    left join public.erp_rows r on not (s->>'new')::boolean and r.id = (s->>'row')::uuid
      and r.company_id = v_co and r.table_id = (s->>'table_id')::uuid;
  return jsonb_build_object('rules', v_rules, 'old', v_old, 'sent', v_sent);
exception when deadlock_detected then
  raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
end; $$;

create function private.erp_auto_named(p_fa text, p_en text)
returns jsonb language sql immutable set search_path to '' as $$
  select jsonb_build_object('name_fa', p_fa, 'name_en', p_en);
$$;

-- A checkbox stores true or nothing. A missing single selection never matches.
create function private.erp_auto_matches(p_values jsonb, p_value jsonb)
returns boolean language sql immutable set search_path to '' as $$
  select case jsonb_typeof(p_values)
    when 'boolean' then p_values = coalesce(p_value, 'false'::jsonb)
    else coalesce(p_values ? (p_value #>> '{}'), false) end;
$$;

-- Resolve one action into normal row input. Explicit nulls suppress defaults.
create function private.erp_auto_values(a public.erp_automations, r public.erp_rows, p_name text)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  f public.erp_fields; src public.erp_fields; fl jsonb; s jsonb; v jsonb; v_cells jsonb := '{}';
  v_notes jsonb := '[]'; v_label jsonb; v_ids text[]; v_id text; v_item jsonb; v_match text;
  v_person public.profiles; v_link uuid[]; v_old uuid[];
begin
  for fl in select x from jsonb_array_elements(a.action->'fills') x loop
    select * into strict f from public.erp_fields where id = (fl->>'field_id')::uuid;
    v_label := private.erp_auto_named(f.name_fa, f.name_en);
    v_ids := '{}';
    for s in select x from jsonb_array_elements(fl->'from') x loop
      case s->>'t'
        when 'actor' then v := to_jsonb(auth.uid());
        when 'today' then v := to_jsonb((now() at time zone 'Asia/Tehran')::date);
        when 'name' then v := to_jsonb(p_name);
        when 'fixed' then v := s->'value';
        when 'field' then
          select * into strict src from public.erp_fields where id = (s->>'field_id')::uuid;
          v := r.cells->src.id::text;
          if src.type = 'auto_number' then
            v := to_jsonb(r.auto_no::text);
          elsif src.type = 'link' then
            v_link := private.erp_link_side(src, r.id);
            if (f.config->>'owner')::boolean then
              v := to_jsonb(v_link);
            else
              v_old := case when a.kind = 'fill' then private.erp_link_side(f, r.id) else '{}'::uuid[] end;
              v := jsonb_build_object('added', v_link, 'removed',
                array(select u from unnest(v_old) u where u <> all(v_link)));
            end if;
          elsif src.type in ('single_select', 'multi_select') and v is not null then
            for v_id in select x from jsonb_array_elements_text(
                case when jsonb_typeof(v) = 'array' then v else jsonb_build_array(v) end) x loop
              select o into v_item from jsonb_array_elements(src.config->'options') o where o->>'id' = v_id;
              select o->>'id' into v_match from jsonb_array_elements(f.config->'options') o
               where (o->>'active')::boolean and exists (
                 select 1 from unnest(array[v_item->>'name_en', v_item->>'name_fa']) n
                  where nullif(n, '') is not null and private.erp_name_key(n) in
                    (private.erp_name_key(o->>'name_en'), private.erp_name_key(o->>'name_fa')))
               limit 1;
              if v_match is null then
                v_notes := v_notes || jsonb_build_object('k','no_option','field',v_label,
                  'value',coalesce(v_item->>'name_fa', v_item->>'name_en', v_id));
              elsif v_match <> all(v_ids) then v_ids := v_ids || v_match;
              end if;
            end loop;
            v := case when f.type = 'single_select' then to_jsonb(v_ids[1])
                      when cardinality(v_ids) > 0 then to_jsonb(v_ids) end;
          end if;
      end case;
      if f.type = 'person' and v is not null then
        for v_id in select x from jsonb_array_elements_text(
            case when jsonb_typeof(v) = 'array' then v else jsonb_build_array(v) end) x loop
          select * into v_person from public.profiles pr where pr.id = v_id::uuid and pr.company_id = a.company_id;
          if not found then perform private.erp_invalid('bad_person', f.id); end if;
          if not v_person.active then
            v_notes := v_notes || jsonb_build_object('k','inactive_person','field',v_label,'value',v_person.full_name);
          elsif v_person.id::text <> all(v_ids) then v_ids := v_ids || v_person.id::text;
          end if;
        end loop;
      end if;
    end loop;
    if f.type = 'person' then
      v := case when cardinality(v_ids) = 0 then null
                when (f.config->>'multiple')::boolean then to_jsonb(v_ids) else to_jsonb(v_ids[1]) end;
    end if;
    v_cells := v_cells || jsonb_build_object(f.id::text, v);
  end loop;

  if a.kind = 'create' then
    select * into strict f from public.erp_fields where id = (a.action->>'link_field_id')::uuid;
    v_cells := v_cells || jsonb_build_object(f.id::text, case when (f.config->>'owner')::boolean
      then jsonb_build_array(r.id) else jsonb_build_object('added',jsonb_build_array(r.id),'removed','[]'::jsonb) end);
    select pf.* into f from public.erp_tables t join public.erp_fields pf on pf.id = t.primary_field_id
     where t.id = (a.action->>'target_table_id')::uuid;
    if f.type = 'text' and not (v_cells ? f.id::text) then
      v_cells := v_cells || jsonb_build_object(f.id::text, p_name);
    end if;
  end if;
  return jsonb_build_object('cells',v_cells,'notes',v_notes);
end; $$;

-- Freeze the trigger decisions before any fill changes a watched value.
create function private.erp_auto_events(p_ctx jsonb, p_rows uuid[])
returns table(rule_id uuid, source_id uuid, reached boolean, trigger_value jsonb)
language sql stable security definer set search_path to '' as $$
  with candidates as (
    select a.id, r.id as rid, a.kind, a.position, i.ord, a.trigger->'values' as vals,
           f.config->'default' as def, (p_ctx->'sent'->r.id::text) ? f.id::text as sent,
           p_ctx->'old'->r.id::text = 'null'::jsonb as fresh,
           p_ctx->'old'->r.id::text->f.id::text as prev, r.cells->f.id::text as val
      from unnest(p_rows) with ordinality i(rid, ord)
      join public.erp_rows r on r.id = i.rid
      join public.erp_automations a on a.table_id = r.table_id and a.active
      join public.erp_fields f on f.id = (a.trigger->>'field_id')::uuid
     where p_ctx->'rules' @> jsonb_build_array(jsonb_build_object('id', a.id, 'version', a.version))
       and private.erp_auto_matches(a.trigger->'values', r.cells->f.id::text)
  )
  select id, rid, case when fresh then sent and val is not null and val is distinct from def
                       else not private.erp_auto_matches(vals, prev)
                            or (kind = 'fill' and val is distinct from prev) end,
         coalesce(val, 'false'::jsonb)
    from candidates
   where not fresh or (sent and val is not null and val is distinct from def)
   order by (kind = 'create'), ord, position, id;
$$;

-- Return exactly the names not yet used. A list and a target share memory across
-- replacement rules. Rules without lists have independent histories.
create function private.erp_auto_names(a public.erp_automations, r public.erp_rows, p_old jsonb, p_reached boolean)
returns setof jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  nf uuid := (a.action->>'names_field_id')::uuid; tt uuid := (a.action->>'target_table_id')::uuid;
  item jsonb; title text;
begin
  if nf is not null and jsonb_array_length(r.cells->nf::text) > 0 then
    for item in select x from jsonb_array_elements(r.cells->nf::text) x loop
      if not p_reached and p_old->nf::text @> jsonb_build_array(jsonb_build_object('id',item->>'id')) then
        continue;
      end if;
      if not exists (select 1 from public.erp_automation_runs u where u.source_row = r.id
            and u.names_field_id = nf and u.target_table_id = tt and u.name_id = (item->>'id')::uuid) then
        return next item;
      end if;
    end loop;
  elsif p_reached and not exists (select 1 from public.erp_automation_runs u where u.source_row = r.id
          and u.name_id is null and ((nf is null and u.names_field_id is null and u.automation_id = a.id)
             or (u.names_field_id = nf and u.target_table_id = tt))) then
    select coalesce(nullif(btrim(r.cells->>t.primary_field_id::text),''), '#' || r.auto_no::text)
      into title from public.erp_tables t where t.id = r.table_id;
    if title is null then perform private.erp_invalid('row_needs_name'); end if;
    return next jsonb_build_object('id',null,'text',title);
  end if;
end; $$;

create function private.erp_automate(p_ctx jsonb, p_rows uuid[], p_confirm text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  a public.erp_automations; r public.erp_rows; tf public.erp_fields; st public.erp_tables; tt public.erp_tables;
  ev record; v_input jsonb; v_opt jsonb; v_names jsonb; v_notes jsonb; item jsonb;
  v_jobs jsonb := '[]'; v_public jsonb := '[]'; v_ask boolean := false; v_token text;
  v_taken jsonb := '{}'; v_key text; v_created jsonb := '[]'; v_row public.erp_rows;
  v_det text; v_cause jsonb; v_field jsonb; v_target uuid;
begin
  if p_ctx is null then return v_created; end if;
  for ev in select * from private.erp_auto_events(p_ctx, p_rows) loop
    select * into strict a from public.erp_automations where id = ev.rule_id;
    select * into strict r from public.erp_rows where id = ev.source_id;
    select * into strict st from public.erp_tables where id = r.table_id;
    v_target := coalesce((a.action->>'target_table_id')::uuid, st.id);
    if a.kind = 'fill' then
      if ev.reached then
        v_input := private.erp_auto_values(a, r, null);
        perform set_config('erp.automation_id',a.id::text,true);
        perform private.erp_row_save(r.id, r.version, st.schema_version, v_input->'cells', null);
        perform set_config('erp.automation_id','',true);
      end if;
      continue;
    end if;

    select * into strict tt from public.erp_tables where id = v_target;
    v_names := '[]'; v_notes := '[]';
    for item in select x from private.erp_auto_names(a, r, p_ctx->'old'->r.id::text, ev.reached) x loop
      -- Two rules can select the same name in this very save, before any run exists.
      v_key := jsonb_build_array(r.id, coalesce(a.action->>'names_field_id',a.id::text), tt.id, item->>'id')::text;
      if v_taken ? v_key then continue; end if;
      v_taken := v_taken || jsonb_build_object(v_key,true);
      v_input := private.erp_auto_values(a, r, item->>'text');
      v_names := v_names || jsonb_build_array(item->>'text');
      v_notes := v_input->'notes';
      v_jobs := v_jobs || jsonb_build_object('rule',a.id,'version',a.version,'source',r.id,'target',tt.id,
        'item',item,'cells',v_input->'cells','notes',v_notes);
    end loop;
    if v_names = '[]'::jsonb then continue; end if;
    v_ask := v_ask or a.ask;
    select * into strict tf from public.erp_fields where id = (a.trigger->>'field_id')::uuid;
    if tf.type = 'checkbox' then v_opt := ev.trigger_value;
    else
      select private.erp_auto_named(o->>'name_fa',o->>'name_en') into v_opt
        from jsonb_array_elements(tf.config->'options') o where o->'id' = ev.trigger_value;
    end if;
    v_public := v_public || jsonb_build_object(
      'rule',private.erp_auto_named(a.name_fa,a.name_en),'why',case when ev.reached then 'reached' else 'names' end,
      'source',jsonb_build_object('table',private.erp_auto_named(st.name_fa,st.name_en),
        'auto_no',r.auto_no,'title',private.erp_row_title(r.id)),
      'trigger',jsonb_build_object('field',private.erp_auto_named(tf.name_fa,tf.name_en),'value',v_opt),
      'target',private.erp_auto_named(tt.name_fa,tt.name_en),'names',v_names,'notes',v_notes);
  end loop;

  if v_ask then
    -- Include the displayed source number and labels. If the caller didn't supply
    -- an id for its new parent, its temporary UUID changes on every attempt.
    v_token := md5(replace(jsonb_build_array(v_jobs,v_public)::text,
      coalesce(p_ctx->>'generated','<new>'), '<new>'));
    if p_confirm is distinct from v_token then
      raise exception 'erp: confirm' using errcode = 'PT409',
        detail = jsonb_build_object('token',v_token,'creates',v_public)::text;
    end if;
  end if;

  for item in select x from jsonb_array_elements(v_jobs) x loop
    select * into strict a from public.erp_automations where id = (item->>'rule')::uuid;
    v_target := (item->>'target')::uuid;
    perform set_config('erp.automation_id',a.id::text,true);
    v_input := private.erp_row_create(v_target, null, item->'cells', null);
    select * into strict v_row from public.erp_rows where id = (v_input->>'id')::uuid;
    insert into public.erp_automation_runs(company_id,automation_id,source_row,names_field_id,name_id,
      target_table_id,created_row,actor)
    values(a.company_id,a.id,(item->>'source')::uuid,(a.action->>'names_field_id')::uuid,
      (item->'item'->>'id')::uuid,v_target,v_row.id,auth.uid());
    perform set_config('erp.automation_id','',true);
    v_created := v_created || jsonb_build_object('id',v_row.id,'table_id',v_target,
      'title',private.erp_row_title(v_row.id),'auto_no',v_row.auto_no,
      'p',v_row.cells->(select t.primary_field_id::text from public.erp_tables t where t.id = v_target));
  end loop;
  return v_created;
exception
  when sqlstate 'PT409' or read_only_sql_transaction then raise;
  when deadlock_detected then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
  when others then
    get stacked diagnostics v_det = pg_exception_detail;
    v_cause := '{"reason":"bad_value"}';
    if sqlstate = '22023' and sqlerrm = 'erp: invalid input' and nullif(v_det,'') is not null then
      v_cause := v_det::jsonb;
    end if;
    if v_cause->>'reason' = 'row_needs_name' then raise; end if;
    if not private.erp_can(v_target,'view') then v_cause := v_cause - 'names' - 'conflicts'; end if;
    select private.erp_auto_named(f.name_fa,f.name_en) into v_field from public.erp_fields f
     where f.id = (v_cause->>'field_id')::uuid and f.company_id = a.company_id;
    raise exception 'erp: invalid input' using errcode = '22023',
      detail = jsonb_build_object('reason','automation','names',jsonb_build_array(coalesce(a.name_fa,a.name_en)),
        'cause',v_cause,'cause_field',v_field)::text;
end; $$;

create or replace function private.erp_log(p_entity text, p_entity_id uuid, p_table uuid, p_row uuid, p_field uuid, p_op text, p_row_version integer, p_old jsonb, p_new jsonb, p_client_op uuid) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  insert into public.erp_changes(id, company_id, actor, client_op, entity, entity_id, table_id, row_id, field_id,
      op, row_version, old, new, form_id, automation_id)
  values (gen_random_uuid(), private.erp_company(), auth.uid(), p_client_op, p_entity, p_entity_id, p_table,
      p_row, p_field, p_op, p_row_version, p_old, p_new,
      case when nullif(current_setting('erp.automation_id', true), '') is null
           then nullif(current_setting('erp.form_id', true), '')::uuid end,
      nullif(current_setting('erp.automation_id', true), '')::uuid);
$$;

create or replace function private.erp_row_create(p_table uuid, p_id uuid, p_cells jsonb, p_client_op uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_res jsonb; v_tbl public.erp_tables; v_id uuid; v_f public.erp_fields;
  v_key text; v_val jsonb; v_new jsonb; v_cells jsonb := '{}'; v_no bigint; v_row public.erp_rows; v_out jsonb;
  v_tabs uuid[] := '{}'; v_tid uuid; v_ids uuid[] := '{}'; v_e jsonb;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  p_cells := coalesce(p_cells, '{}'::jsonb);
  if jsonb_typeof(p_cells) <> 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    -- keys -> fields; lookup / rollup values are never written
    for v_key in select k.key from jsonb_each(p_cells) k loop
      begin
        select * into v_f from public.erp_fields f where f.id = v_key::uuid and f.table_id = p_table;
      exception when invalid_text_representation then
        perform private.erp_invalid('bad_value');
      end;
      if not found or v_f.type in ('lookup', 'rollup') then perform private.erp_invalid('bad_value'); end if;
      if v_f.type = 'link' then v_tabs := v_tabs || (v_f.config->>'target_table_id')::uuid; end if;
    end loop;
    -- table locks in one uuid order: own table for no key update (it bumps auto_seq), link targets for share
    for v_tid in select distinct x from unnest(array[p_table] || v_tabs) x order by x loop
      if v_tid = p_table then
        select * into v_tbl from public.erp_tables where id = p_table and company_id = v_co for no key update;
        if not found then raise exception 'erp: forbidden' using errcode = '42501'; end if;
      else
        perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co for share;
      end if;
    end loop;
    v_res := private.erp_op_get(p_client_op);
    if v_res is not null then return v_res; end if;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    v_id := coalesce(p_id, gen_random_uuid());
    if exists (select 1 from public.erp_rows r where r.id = v_id) then perform private.erp_invalid('bad_value'); end if;
    for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
      select * into v_f from public.erp_fields f where f.id = v_key::uuid and f.table_id = p_table;
      if v_f.type = 'link' then continue; end if;
      v_new := private.erp_cell(v_f, v_val);
      if v_new is not null then v_cells := v_cells || jsonb_build_object(v_key, v_new); end if;
    end loop;
    -- defaults (FR-104): each active field with a default whose key is absent from the sent cells; a sent null wins
    for v_f in select x.* from public.erp_fields x
                where x.table_id = p_table and x.active and x.config ? 'default'
                  and x.type in ('single_select', 'multi_select', 'checkbox') order by x.position, x.id loop
      if p_cells ? v_f.id::text then continue; end if;
      v_new := case v_f.type
        when 'checkbox' then 'true'::jsonb
        when 'single_select' then
          (select to_jsonb(o ->> 'id') from jsonb_array_elements(coalesce(v_f.config -> 'options', '[]'::jsonb)) o
            where o ->> 'id' = v_f.config ->> 'default' and (o ->> 'active')::boolean)
        else
          (select jsonb_agg(d.v order by d.ord) from jsonb_array_elements(coalesce(v_f.config -> 'default', '[]'::jsonb)) with ordinality d(v, ord)
            where exists (select 1 from jsonb_array_elements(coalesce(v_f.config -> 'options', '[]'::jsonb)) o
                           where o ->> 'id' = d.v #>> '{}' and (o ->> 'active')::boolean))
        end;
      if v_new is not null then v_cells := v_cells || jsonb_build_object(v_f.id::text, v_new); end if;
    end loop;
    perform private.erp_city_check(p_table, v_cells, null);
    if exists (select 1 from public.erp_fields f where f.table_id = p_table and f.type = 'auto_number') then
      update public.erp_tables set auto_seq = auto_seq + 1 where id = p_table returning auto_seq into v_no;
    end if;
    insert into public.erp_rows(id, company_id, table_id, cells, version, auto_no, created_by, updated_by, automation_id)
      values (v_id, v_co, p_table, v_cells, 1, v_no, auth.uid(), auth.uid(),
              nullif(current_setting('erp.automation_id', true), '')::uuid) returning * into v_row;
    perform private.erp_log('row', v_id, p_table, v_id, null, 'create', 1, null, v_cells, p_client_op);
    -- links: lock every requested row in one uuid order, then write the edges
    if v_tabs <> '{}' then
      for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
        select * into v_f from public.erp_fields f where f.id = v_key::uuid;
        if v_f.type = 'link' then v_ids := v_ids || private.erp_link_touch(v_f, v_id, v_val); end if;
      end loop;
      perform 1 from (select id from public.erp_rows where id = any(v_ids) order by id for update) l;
      for v_key, v_val in select k.key, k.value from jsonb_each(p_cells) k loop
        select * into v_f from public.erp_fields f where f.id = v_key::uuid;
        if v_f.type <> 'link' then continue; end if;
        v_e := private.erp_link_set(v_f, v_id, v_val, p_client_op);
        if v_e is not null then
          perform private.erp_log('row', v_id, p_table, v_id, v_f.id, 'update', 1,
            nullif(v_e->'o', 'null'::jsonb), nullif(v_e->'n', 'null'::jsonb), p_client_op);
        end if;
      end loop;
    end if;
    v_out := private.erp_row_out(v_row);
    perform private.erp_op_put(p_client_op, 'create_row', v_out);
    return v_out;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  when deadlock_detected then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
  end;
end; $$;

create or replace function private.erp_row_json(r public.erp_rows) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select jsonb_build_object('id', r.id, 'version', r.version, 'auto_no', r.auto_no, 'cells', r.cells,
    'created_at', r.created_at, 'created_by', r.created_by, 'updated_at', r.updated_at, 'updated_by', r.updated_by)
    || case when r.automation_id is not null then '{"by_rule":true}'::jsonb else '{}'::jsonb end
    || case when private.erp_rial(r.table_id, r.cells) = '{}'::jsonb then '{}'::jsonb
            else jsonb_build_object('rial', private.erp_rial(r.table_id, r.cells)) end;
$$;

create or replace function private.erp_row_mine(p_row uuid, p_uid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (select 1 from public.erp_rows r where r.id = p_row and r.deleted_at is null and r.automation_id is null and r.created_by = p_uid)
      or private.erp_is_assigned(p_row, p_uid);
$$;

create or replace function public.app_erp_my_rows(p_table uuid DEFAULT NULL::uuid, p_search text DEFAULT ''::text, p_offset integer DEFAULT 0, p_limit integer DEFAULT 50) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_key text; v_rows jsonb; v_total int;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if char_length(coalesce(p_search, '')) > 200 or p_offset is null or p_offset < 0
     or p_limit is null or p_limit not between 1 and 100 then
    perform private.erp_invalid('bad_value'); end if;
  v_key := private.erp_name_key(coalesce(p_search, ''));
  with m as (
    select r.id, r.table_id, r.cells -> t.primary_field_id::text as p, r.auto_no, r.updated_at,
           (r.automation_id is null and r.created_by = auth.uid()) as created, private.erp_is_assigned(r.id, auth.uid()) as assigned
      from public.erp_rows r
      join public.erp_tables t on t.id = r.table_id and t.retired_at is null
     where r.company_id = v_co and r.deleted_at is null and (p_table is null or r.table_id = p_table)
       and not exists (select 1 from public.erp_modules mo where mo.id = t.module_id and mo.retired_at is not null)
       and private.erp_can(t.id, 'view') and private.erp_row_mine(r.id, auth.uid())
       and (v_key = '' or strpos(private.erp_name_key(coalesce(r.cells ->> t.primary_field_id::text, '')), v_key) > 0
            or strpos(coalesce(r.auto_no::text, ''), v_key) > 0))
  select (select count(*) from m),
         coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'table_id', q.table_id, 'p', q.p, 'auto_no', q.auto_no,
                                    'updated_at', q.updated_at, 'created', q.created, 'assigned', q.assigned)
                                    order by q.updated_at desc, q.id)
                     from (select * from m order by updated_at desc, id offset p_offset limit p_limit) q), '[]'::jsonb)
    into v_total, v_rows;
  return jsonb_build_object('rows', v_rows, 'total', v_total);
end; $$;

create or replace function public.app_erp_row_history(p_row uuid, p_before_seq bigint DEFAULT NULL::bigint, p_limit integer DEFAULT 50) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_r public.erp_rows; v_lim int := least(100, greatest(1, coalesce(p_limit, 50)));
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_r from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_r.deleted_at is not null and not private.erp_can_build() then
    raise exception 'erp: not found' using errcode = 'P0002'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('seq', h.seq::text, 'at', h.at,
           'actor_name', coalesce(pr.full_name, ''),
           'op', case h.op when 'create' then 'create' when 'delete' then 'delete' else 'update' end,
           'field_id', h.field_id,
           'old', case when h.op in ('create', 'delete') then null else h.old end,
           'new', case when h.op in ('create', 'delete') then null else h.new end)
         || case when au.id is not null then jsonb_build_object('automation',
              jsonb_build_object('id',au.id,'name_fa',au.name_fa,'name_en',au.name_en,'active',au.active))
            else '{}'::jsonb end
         || case when fo.id is not null then jsonb_build_object('form', jsonb_build_object('id', fo.id, 'name_fa', fo.name_fa, 'name_en', fo.name_en, 'active', fo.active)) else '{}'::jsonb end
         || case when lf.type = 'link' and h.op not in ('create', 'delete') then jsonb_build_object('refs',
              (select coalesce(jsonb_object_agg(u.id::text,
                        jsonb_build_object('p', coalesce(rr.cells -> pf.id::text, 'null'::jsonb), 'deleted', rr.deleted_at is not null)
                        || case when pf.type = 'auto_number' then jsonb_build_object('auto_no', rr.auto_no) else '{}'::jsonb end),
                      '{}'::jsonb)
                 from unnest(private.erp_uuids(h.old) || private.erp_uuids(h.new)
                             || private.erp_uuids(h.new -> 'added') || private.erp_uuids(h.new -> 'removed')) as u(id)
                 join public.erp_rows rr on rr.id = u.id and rr.company_id = v_co
                 join public.erp_tables tp on tp.id = (lf.config ->> 'target_table_id')::uuid
                 join public.erp_fields pf on pf.id = tp.primary_field_id))
            else '{}'::jsonb end
         order by h.seq desc)
      from (select c.* from public.erp_changes c
             where c.row_id = p_row and c.company_id = v_co and (p_before_seq is null or c.seq < p_before_seq)
             order by c.seq desc limit v_lim) h
      left join public.profiles pr on pr.id = h.actor
      left join public.erp_automations au on au.id = h.automation_id and au.company_id = v_co
      left join public.erp_forms fo on fo.id = h.form_id and fo.company_id = v_co
      left join public.erp_fields lf on lf.id = h.field_id and lf.company_id = v_co), '[]'::jsonb);
end; $$;

drop function public.app_erp_create_row(uuid,uuid,jsonb,uuid);
create or replace function public.app_erp_create_row(p_table uuid, p_id uuid DEFAULT NULL::uuid, p_cells jsonb DEFAULT '{}'::jsonb, p_client_op uuid DEFAULT NULL::uuid, p_confirm text default null) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare   v_out jsonb; v_ctx jsonb; v_created jsonb; v_generated boolean := p_id is null;
begin
  if private.erp_company() is null or not private.erp_can(p_table, 'edit') then
    raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  p_id := coalesce(p_id, gen_random_uuid());
  v_ctx := private.erp_auto_begin(jsonb_build_array(jsonb_build_object(
    'row',p_id,'table_id',p_table,'new',true,'cells',p_cells)));
  if v_ctx is null then return private.erp_row_create(p_table, p_id, p_cells, p_client_op); end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  perform private.erp_row_create(p_table, p_id, p_cells, p_client_op);
  if v_generated then v_ctx := v_ctx || jsonb_build_object('generated',p_id); end if;
  v_created := private.erp_automate(v_ctx, array[p_id], p_confirm);
  select private.erp_row_out(r) into v_out from public.erp_rows r where r.id = p_id;
  if v_created <> '[]'::jsonb then v_out := v_out || jsonb_build_object('created',v_created); end if;
  if p_client_op is not null then
    update public.erp_ops o set result = v_out where o.company_id = private.erp_company()
       and o.client_op = p_client_op and o.actor = auth.uid();
  end if;
  return v_out;
end; $$;

revoke all on function public.app_erp_create_row(uuid,uuid,jsonb,uuid,text) from public, anon;
grant execute on function public.app_erp_create_row(uuid,uuid,jsonb,uuid,text) to authenticated;

drop function public.app_erp_save_row(uuid,integer,integer,jsonb,uuid);
create or replace function public.app_erp_save_row(p_row uuid, p_base_version integer, p_schema_version integer, p_cells jsonb, p_client_op uuid DEFAULT NULL::uuid, p_confirm text default null) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_table uuid;
  v_out jsonb; v_ctx jsonb; v_created jsonb;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select r.table_id into v_table from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can(v_table, 'edit') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  v_ctx := private.erp_auto_begin(jsonb_build_array(jsonb_build_object(
    'row',p_row,'table_id',v_table,'new',false,'cells',p_cells)));
  if v_ctx is null then return private.erp_row_save(p_row, p_base_version, p_schema_version, p_cells, p_client_op); end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  perform private.erp_row_save(p_row, p_base_version, p_schema_version, p_cells, p_client_op);
  v_created := private.erp_automate(v_ctx, array[p_row], p_confirm);
  select private.erp_row_out(r) into v_out from public.erp_rows r where r.id = p_row;
  if v_created <> '[]'::jsonb then v_out := v_out || jsonb_build_object('created',v_created); end if;
  if p_client_op is not null then
    update public.erp_ops o set result = v_out where o.company_id = private.erp_company()
       and o.client_op = p_client_op and o.actor = auth.uid();
  end if;
  return v_out;
end; $$;

revoke all on function public.app_erp_save_row(uuid,integer,integer,jsonb,uuid,text) from public, anon;
grant execute on function public.app_erp_save_row(uuid,integer,integer,jsonb,uuid,text) to authenticated;

drop function public.app_erp_submit_form(uuid,integer,integer,jsonb,uuid,integer,uuid,jsonb);
create or replace function public.app_erp_submit_form(p_form uuid, p_form_version integer, p_schema_version integer, p_cells jsonb, p_row uuid DEFAULT NULL::uuid, p_base_version integer DEFAULT NULL::integer, p_client_op uuid DEFAULT NULL::uuid, p_new jsonb DEFAULT NULL::jsonb, p_confirm text default null) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_co uuid := private.erp_company(); v_f public.erp_forms; v_t public.erp_tables;
  v_out jsonb; v_id uuid; v_miss text[]; v_edit boolean; v_cells jsonb;
  v_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_new jsonb; v_n int := 0; v_i int; v_e jsonb; v_x text;
  v_nid uuid[] := '{}'; v_nfield uuid[] := '{}'; v_nform uuid[] := '{}'; v_ntab uuid[] := '{}'; v_ncells jsonb[] := '{}';
  v_cf public.erp_forms; v_ct public.erp_tables; v_pf public.erp_fields; v_c jsonb; v_cid uuid; v_cfld public.erp_fields;
  v_key text; v_state text; v_msg text; v_det text; v_upd uuid[]; v_shr uuid[]; v_tid uuid;
  v_saves jsonb; v_ctx jsonb; v_created jsonb; v_generated boolean := p_row is null;
  v_cnt int; v_ckey text; v_cpart text; v_rows jsonb := '[]'::jsonb; v_r public.erp_rows;
begin
  if v_co is null then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_forms f where f.id = p_form and f.company_id = v_co for share;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if not private.erp_can_form(p_form) then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;
  select * into v_t from public.erp_tables t where t.id = v_f.table_id;
  if not v_f.active or v_t.retired_at is not null
     or exists (select 1 from public.erp_modules m where m.id = v_t.module_id and m.retired_at is not null) then
    perform private.erp_invalid('retired'); end if;
  if p_form_version is distinct from v_f.version then
    raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"form","conflicts":[]}'; end if;
  v_edit := private.erp_can(v_f.table_id, 'edit');
  v_cells := private.erp_form_cells(v_f, p_cells, v_edit);

  -- 2. parse p_new
  v_new := coalesce(p_new, '[]'::jsonb);
  if jsonb_typeof(v_new) = 'null' then v_new := '[]'::jsonb; end if;
  if jsonb_typeof(v_new) <> 'array' then perform private.erp_invalid('bad_value'); end if;
  v_n := jsonb_array_length(v_new);
  if v_n > 20 then perform private.erp_invalid('too_many_new'); end if;
  for v_i in 1..v_n loop
    v_e := v_new -> (v_i - 1);
    if jsonb_typeof(v_e) <> 'object' or (select count(*) from jsonb_object_keys(v_e)) <> 5
       or not (v_e ?& array['id', 'form', 'form_version', 'field', 'cells']) then
      perform private.erp_invalid('bad_value'); end if;
    if jsonb_typeof(v_e -> 'id') <> 'string' or jsonb_typeof(v_e -> 'form') <> 'string'
       or jsonb_typeof(v_e -> 'field') <> 'string' or jsonb_typeof(v_e -> 'form_version') <> 'number'
       or jsonb_typeof(v_e -> 'cells') <> 'object'
       or lower(v_e ->> 'id') !~ v_re or lower(v_e ->> 'form') !~ v_re or lower(v_e ->> 'field') !~ v_re then
      perform private.erp_invalid('bad_value'); end if;
    v_cid := lower(v_e ->> 'id')::uuid;
    if v_cid = any(v_nid) or v_cid is not distinct from p_row then
      perform private.erp_invalid_row('bad_value', null, v_cid); end if;
    v_nid := v_nid || v_cid;
    v_nfield := v_nfield || lower(v_e ->> 'field')::uuid;
    v_nform := v_nform || lower(v_e ->> 'form')::uuid;
  end loop;

  -- 3. per new row: its checks (errors carry new_row)
  for v_i in 1..v_n loop
    v_e := v_new -> (v_i - 1);
    begin
      select * into v_pf from public.erp_fields x where x.id = v_nfield[v_i] and x.table_id = v_f.table_id
        and x.type = 'link' and x.active;
      if not found or not exists (select 1 from jsonb_array_elements(v_f.items) it
            where it ->> 't' = 'field' and it ->> 'field_id' = v_nfield[v_i]::text and it ->> 'new_form' = v_nform[v_i]::text) then
        perform private.erp_invalid('bad_value', v_nfield[v_i]); end if;
      select * into v_cf from public.erp_forms g where g.id = v_nform[v_i] and g.company_id = v_co for share;
      if not found or not v_cf.active or v_cf.kind <> 'create'
         or v_cf.table_id is distinct from (v_pf.config ->> 'target_table_id')::uuid then
        perform private.erp_invalid('bad_value', v_nfield[v_i]); end if;
      select * into v_ct from public.erp_tables t where t.id = v_cf.table_id;
      if v_ct.retired_at is not null
         or exists (select 1 from public.erp_modules m where m.id = v_ct.module_id and m.retired_at is not null) then
        perform private.erp_invalid('bad_value', v_nfield[v_i]); end if;
      if not private.erp_can_form(v_cf.id) then raise exception 'erp: forbidden' using errcode = '42501'; end if;
      if (v_e ->> 'form_version')::numeric is distinct from v_cf.version::numeric then
        raise exception 'erp: conflict' using errcode = 'PT409',
          detail = jsonb_build_object('reason', 'form', 'conflicts', '[]'::jsonb, 'form_id', v_cf.id)::text; end if;
      if exists (select 1 from public.erp_rows r where r.id = v_nid[v_i]) then
        perform private.erp_invalid('bad_value'); end if;
      v_c := private.erp_form_cells(v_cf, v_e -> 'cells', private.erp_can(v_cf.table_id, 'edit'));
      if v_pf.config ->> 'reverse_field_id' is not null and v_c ? (v_pf.config ->> 'reverse_field_id') then
        perform private.erp_invalid('bad_value', (v_pf.config ->> 'reverse_field_id')::uuid); end if;
      for v_key in select k.key from jsonb_each(v_c) k loop
        select * into v_cfld from public.erp_fields x where x.id = v_key::uuid;
        if v_cfld.type = 'link' and exists (
             select 1 from jsonb_array_elements(case jsonb_typeof(v_c -> v_key) when 'array' then v_c -> v_key
                      when 'object' then coalesce(v_c -> v_key -> 'added', '[]'::jsonb) || coalesce(v_c -> v_key -> 'removed', '[]'::jsonb)
                      else '[]'::jsonb end) z
              where jsonb_typeof(z) = 'string' and lower(z #>> '{}') = any(array(select u::text from unnest(v_nid) u))) then
          perform private.erp_invalid('bad_value', v_cfld.id); end if;
      end loop;
      v_ntab := v_ntab || v_cf.table_id;
      v_ncells := v_ncells || v_c;
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text, v_det = pg_exception_detail;
      raise exception using errcode = v_state, message = v_msg,
        detail = private.erp_detail_add(v_det, jsonb_build_object('new_row', v_nid[v_i]));
    end;
  end loop;

  -- 4. references: each new row occurs exactly once, added / listed, under its own field
  for v_i in 1..v_n loop
    v_cnt := 0; v_ckey := null; v_cpart := null;
    for v_key, v_x in
      select c.key, x.part
        from jsonb_each(v_cells) c
        join public.erp_fields f on f.id = c.key::uuid and f.type = 'link'
        cross join lateral (
          select 'a' as part, e from jsonb_array_elements(case when jsonb_typeof(c.value) = 'array' then c.value else '[]'::jsonb end) e
          union all
          select 'added', e from jsonb_array_elements(case when jsonb_typeof(c.value) = 'object' and jsonb_typeof(c.value -> 'added') = 'array'
                                                          then c.value -> 'added' else '[]'::jsonb end) e
          union all
          select 'removed', e from jsonb_array_elements(case when jsonb_typeof(c.value) = 'object' and jsonb_typeof(c.value -> 'removed') = 'array'
                                                            then c.value -> 'removed' else '[]'::jsonb end) e) x
       where jsonb_typeof(x.e) = 'string' and lower(x.e #>> '{}') = v_nid[v_i]::text
    loop
      v_cnt := v_cnt + 1; v_ckey := v_key; v_cpart := v_x;
    end loop;
    if v_cnt <> 1 or v_cpart = 'removed' or v_ckey is distinct from v_nfield[v_i]::text then
      perform private.erp_invalid_row('bad_value', v_nfield[v_i], v_nid[v_i]); end if;
  end loop;

  -- 5. locks: parent + new rows' tables for no key update, link targets for share, one uuid order
  if v_n > 0 then
    v_upd := array[v_f.table_id] || v_ntab;
    v_shr := '{}'::uuid[];
    for v_key in select c.key from jsonb_each(v_cells) c loop
      select * into v_cfld from public.erp_fields x where x.id = v_key::uuid;
      if v_cfld.type = 'link' then v_shr := v_shr || (v_cfld.config ->> 'target_table_id')::uuid; end if;
    end loop;
    for v_i in 1..v_n loop
      for v_key in select c.key from jsonb_each(v_ncells[v_i]) c loop
        select * into v_cfld from public.erp_fields x where x.id = v_key::uuid;
        if v_cfld.type = 'link' then v_shr := v_shr || (v_cfld.config ->> 'target_table_id')::uuid; end if;
      end loop;
    end loop;
  end if;
  if v_f.kind = 'create' then p_row := coalesce(p_row, gen_random_uuid());
  elsif p_row is null then perform private.erp_invalid('bad_value'); end if;
  v_saves := jsonb_build_array(jsonb_build_object('row',p_row,'table_id',v_f.table_id,
    'new',v_f.kind = 'create','cells',v_cells));
  for v_i in 1..v_n loop
    v_saves := v_saves || jsonb_build_object('row',v_nid[v_i],'table_id',v_ntab[v_i],
      'new',true,'cells',v_ncells[v_i]);
  end loop;
  v_ctx := private.erp_auto_begin(v_saves, v_upd, v_shr);
  if v_ctx is null and v_n > 0 then
    for v_tid in select s.x from (select unnest(v_upd) as x union select unnest(v_shr)) s where s.x is not null order by s.x loop
      if v_tid = any(v_upd) then
        perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co for no key update;
      else
        perform 1 from public.erp_tables t where t.id = v_tid and t.company_id = v_co for share;
      end if;
    end loop;
  end if;
  -- a retry of a call that committed while this one waited for the locks gets that call's result
  v_out := private.erp_op_get(p_client_op);
  if v_out is not null then return v_out; end if;

  -- 6. create the new rows, in order, under their child forms
  for v_i in 1..v_n loop
    begin
      perform set_config('erp.form_id', v_nform[v_i]::text, true);
      perform private.erp_row_create(v_ntab[v_i], v_nid[v_i], v_ncells[v_i], null);
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text, v_det = pg_exception_detail;
      raise exception using errcode = v_state, message = v_msg,
        detail = private.erp_detail_add(v_det, jsonb_build_object('new_row', v_nid[v_i]));
    end;
  end loop;

  -- 7. the parent, exactly as before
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

  -- 8. required: parent, then each new row
  v_miss := private.erp_form_missing(v_f, v_id);
  if v_miss is not null then perform private.erp_invalid('required', null, null, v_miss); end if;
  for v_i in 1..v_n loop
    select * into v_cf from public.erp_forms g where g.id = v_nform[v_i];
    v_miss := private.erp_form_missing(v_cf, v_nid[v_i]);
    if v_miss is not null then
      raise exception 'erp: invalid input' using errcode = '22023',
        detail = jsonb_build_object('reason', 'required', 'names', to_jsonb(v_miss), 'new_row', v_nid[v_i])::text;
    end if;
  end loop;

  -- One decision covers the parent and all new rows. Re-read after fills and reverse links.
  if v_ctx is not null then
    if v_generated then v_ctx := v_ctx || jsonb_build_object('generated',v_id); end if;
    v_created := private.erp_automate(v_ctx, array[v_id] || v_nid, p_confirm);
    select private.erp_row_out(r) into v_out from public.erp_rows r where r.id = v_id;
    if v_created <> '[]'::jsonb then v_out := v_out || jsonb_build_object('created',v_created); end if;
  end if;

  -- 9. result
  for v_i in 1..v_n loop
    select * into v_r from public.erp_rows r where r.id = v_nid[v_i];
    v_rows := v_rows || jsonb_build_array(jsonb_build_object('id', v_r.id, 'table_id', v_r.table_id,
      'p', v_r.cells -> (select t.primary_field_id::text from public.erp_tables t where t.id = v_r.table_id),
      'auto_no', v_r.auto_no));
  end loop;
  v_out := v_out || jsonb_build_object('new_rows', v_rows);
  if p_client_op is not null then
    update public.erp_ops o set result = v_out
     where o.company_id = v_co and o.client_op = p_client_op and o.actor = auth.uid();
  end if;
  perform set_config('erp.form_id', '', true);
  return v_out;
end; $_$;

revoke all on function public.app_erp_submit_form(uuid,integer,integer,jsonb,uuid,integer,uuid,jsonb,text) from public, anon;
grant execute on function public.app_erp_submit_form(uuid,integer,integer,jsonb,uuid,integer,uuid,jsonb,text) to authenticated;

revoke all on function private.erp_auto_rules(jsonb) from public,anon,authenticated;
revoke all on function private.erp_auto_begin(jsonb,uuid[],uuid[]) from public,anon,authenticated;
revoke all on function private.erp_auto_named(text,text) from public,anon,authenticated;
revoke all on function private.erp_auto_matches(jsonb,jsonb) from public,anon,authenticated;
revoke all on function private.erp_auto_values(public.erp_automations,public.erp_rows,text) from public,anon,authenticated;
revoke all on function private.erp_auto_events(jsonb,uuid[]) from public,anon,authenticated;
revoke all on function private.erp_auto_names(public.erp_automations,public.erp_rows,jsonb,boolean) from public,anon,authenticated;
revoke all on function private.erp_automate(jsonb,uuid[],text) from public,anon,authenticated;
