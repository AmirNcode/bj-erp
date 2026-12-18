-- FR-105, PR 57. Replace function bodies only. Keep the existing signatures, grants and lock order.
-- A23/A24/A28: compare kept links after fills. A32: leave new subform rows alone.
-- A43: include implicit text names in chain checks, including when the primary changes.

CREATE OR REPLACE FUNCTION private.erp_auto_begin(p_saves jsonb, p_update uuid[] DEFAULT '{}'::uuid[], p_share uuid[] DEFAULT '{}'::uuid[]) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
             where a.id = any(v_rule_ids) and a.kind in ('create', 'update'));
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

  -- Links live outside cells. Snapshot watched links AND sources of kept copies before any fill.
  with links as (
    select a.table_id, (a.trigger->>'field_id')::uuid as fid
      from public.erp_automations a where a.id = any(v_rule_ids)
    union
    select a.table_id, (src->>'field_id')::uuid
      from public.erp_automations a, jsonb_array_elements(a.action->'fills') fl,
           jsonb_array_elements(fl->'from') src
     where a.id = any(v_rule_ids) and a.kind = 'create' and fl->'keep' = 'true'::jsonb and src->>'t' = 'field'
  )
  select jsonb_object_agg(s->>'row', r.cells || coalesce((
           select jsonb_object_agg(f.id::text, private.erp_auto_value(f, r)) from links l
             join public.erp_fields f on f.id = l.fid and f.type = 'link'
            where l.table_id = r.table_id), '{}'::jsonb)), jsonb_object_agg(s->>'row', s->'cells')
    into v_old, v_sent from jsonb_array_elements(p_saves) s
    left join public.erp_rows r on not (s->>'new')::boolean and r.id = (s->>'row')::uuid
      and r.company_id = v_co and r.table_id = (s->>'table_id')::uuid;
  return jsonb_build_object('rules', v_rules, 'old', v_old, 'sent', v_sent);
exception when deadlock_detected then
  raise exception 'erp: conflict' using errcode = 'PT409', detail = '{"reason":"busy","conflicts":[]}';
end; $$;

CREATE OR REPLACE FUNCTION private.erp_auto_writes(a public.erp_automations) RETURNS TABLE(field_id uuid, fill jsonb)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  with fills as (
    select (x ->> 'field_id')::uuid as fid, x
      from jsonb_array_elements(case when jsonb_typeof(a.action -> 'fills') = 'array' then a.action -> 'fills' else '[]'::jsonb end) x
  ), extra as (
    select nullif(a.action ->> 'link_field_id', '')::uuid as fid where a.kind = 'create'
    union select private.erp_auto_link_back(nullif(a.action ->> 'link_field_id', '')::uuid) where a.kind = 'create'
    union select private.erp_auto_link_back(fills.fid) from fills
    union select c.id from fills join public.erp_fields c on c.type = 'city' and c.config ->> 'province_field_id' = fills.fid::text
           where c.id not in (select f2.fid from fills f2 where f2.fid is not null)
  )
  select fills.fid, fills.x from fills
  union all select extra.fid, '{"from":[{"t":"field"}]}'::jsonb from extra where extra.fid is not null
  -- erp_auto_values supplies a name even when the primary changed after this rule was saved.
  union all select f.id, '{"from":[{"t":"name"}]}'::jsonb
    from public.erp_tables t join public.erp_fields f on f.id = t.primary_field_id
   where a.kind = 'create' and t.id = (a.action->>'target_table_id')::uuid and f.type = 'text'
     and not exists (select 1 from fills where fills.fid = f.id);
$$;

CREATE OR REPLACE FUNCTION private.erp_automate(p_ctx jsonb, p_rows uuid[], p_confirm text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  a public.erp_automations; r public.erp_rows; tf public.erp_fields; st public.erp_tables; tt public.erp_tables;
  ev record; v_input jsonb; v_opt jsonb; v_names jsonb; v_notes jsonb; item jsonb;
  v_jobs jsonb := '[]'; v_public jsonb := '[]'; v_ask boolean := false; v_token text;
  v_taken jsonb := '{}'; v_key text; v_created jsonb := '[]'; v_row public.erp_rows;
  v_det text; v_cause jsonb; v_field jsonb; v_target uuid;
  v_events jsonb; v_keys text[]; v_go text[]; v_cells jsonb; v_title text; run record; v_updated jsonb := '[]'; tr public.erp_rows;
  v_stay jsonb; v_linked uuid[]; v_skipped jsonb := '[]';
begin
  if p_ctx is null then return '{}'; end if;
  select coalesce(jsonb_agg(to_jsonb(e) order by e.o), '[]') into v_events
    from private.erp_auto_events(p_ctx, p_rows) with ordinality e(rule_id, source_id, reached, trigger_value, o);

  -- 1. fill
  for ev in select * from jsonb_to_recordset(v_events) as e(rule_id uuid, source_id uuid, reached boolean) loop
    select * into strict a from public.erp_automations where id = ev.rule_id;
    if a.kind <> 'fill' or not ev.reached then continue; end if;
    select * into strict r from public.erp_rows where id = ev.source_id;
    select * into strict st from public.erp_tables where id = r.table_id;
    v_target := st.id;
    v_input := private.erp_auto_values(a, r, null);
    perform set_config('erp.automation_id',a.id::text,true);
    perform private.erp_row_save(r.id, r.version, st.schema_version, v_input->'cells', null);
    perform set_config('erp.automation_id','',true);
  end loop;

  -- 2. keep up to date (A22-A28): the rows each rule created follow the source fields this save changed
  for a in select x.* from public.erp_automations x
            where x.active and x.kind = 'create' and x.action->'fills' @> '[{"keep":true}]'
              and p_ctx->'rules' @> jsonb_build_array(jsonb_build_object('id', x.id, 'version', x.version))
            order by x.position, x.id loop
    v_target := (a.action->>'target_table_id')::uuid;
    for r in select x.* from public.erp_rows x where x.id = any(p_rows) and x.table_id = a.table_id
                and jsonb_typeof(p_ctx->'old'->x.id::text) = 'object' order by x.id loop
      select * into strict st from public.erp_tables where id = r.table_id;
      v_keys := array(
        select distinct private.erp_auto_group(f)
          from jsonb_array_elements(a.action->'fills') fl join public.erp_fields f on f.id = (fl->>'field_id')::uuid
          cross join lateral jsonb_array_elements(fl->'from') s
          join public.erp_fields src on src.id = case s->>'t' when 'field' then (s->>'field_id')::uuid when 'name' then st.primary_field_id end
         where fl->'keep' = 'true'::jsonb
           and case when src.type = 'link' then
                      nullif(p_ctx->'old'->r.id::text->src.id::text, 'null'::jsonb)
                        is distinct from private.erp_auto_value(src, r)
                    else (p_ctx->'old'->r.id::text->src.id::text) is distinct from (r.cells->src.id::text) end);
      if cardinality(v_keys) = 0 then continue; end if;
      v_title := coalesce(nullif(btrim(r.cells->>st.primary_field_id::text), ''), '#' || r.auto_no::text);
      select private.erp_link_side(bk, r.id) into v_linked from public.erp_fields lf
        join public.erp_fields bk on bk.id = (lf.config->>'reverse_field_id')::uuid where lf.id = (a.action->>'link_field_id')::uuid;
      for run in select u.created_row, u.name_id from public.erp_automation_runs u join public.erp_rows cr on cr.id = u.created_row
                  where u.automation_id = a.id and u.source_row = r.id and cr.deleted_at is null
                    and u.created_row = any(v_linked) order by u.created_row loop
        v_go := array(select k from unnest(v_keys) k where k <> all(private.erp_auto_hand(run.created_row)));
        if cardinality(v_go) = 0 then continue; end if;
        v_input := private.erp_auto_values(a, r, v_title, run.created_row);
        select jsonb_object_agg(f.id, v_input->'cells'->f.id::text) into v_cells
          from jsonb_array_elements(a.action->'fills') fl join public.erp_fields f on f.id = (fl->>'field_id')::uuid
         where fl->'keep' = 'true'::jsonb and private.erp_auto_group(f) = any(v_go)
           and not (fl->'from' @> '[{"t":"name"}]' and (run.name_id is not null or v_title is null))
           -- a value that can't be carried over (no such option, inactive person) leaves the old one: nobody is asked here
           and not (coalesce(v_input->'cells'->f.id::text, 'null'::jsonb) = 'null'::jsonb
                    and v_input->'notes' @> jsonb_build_array(jsonb_build_object('field', private.erp_auto_named(f.name_fa, f.name_en))));
        if v_cells is null then continue; end if;
        perform set_config('erp.automation_id',a.id::text,true);
        perform private.erp_row_save(cr.id, cr.version, t.schema_version, v_cells, null)
          from public.erp_rows cr join public.erp_tables t on t.id = cr.table_id where cr.id = run.created_row;
        perform set_config('erp.automation_id','',true);
      end loop;
    end loop;
  end loop;

  -- 3. plan the updates and creations, ask once
  for ev in select * from jsonb_to_recordset(v_events) as e(rule_id uuid, source_id uuid, reached boolean, trigger_value jsonb) loop
    select * into strict a from public.erp_automations where id = ev.rule_id;
    select * into strict r from public.erp_rows where id = ev.source_id;
    select * into strict st from public.erp_tables where id = r.table_id;
    v_target := coalesce((a.action->>'target_table_id')::uuid, st.id);
    if a.kind = 'fill' then continue; end if;

    select * into strict tt from public.erp_tables where id = v_target;
    v_names := '[]'; v_notes := '[]';
    if a.kind = 'update' then
      if not ev.reached then continue; end if;
      v_stay := '[]';
      for tr in select x.* from public.erp_fields lf
                  join public.erp_fields bk on bk.id = (lf.config->>'reverse_field_id')::uuid
                  cross join lateral unnest(private.erp_link_side(bk, r.id)) with ordinality l(id, o)
                  join public.erp_rows x on x.id = l.id and x.table_id = tt.id and x.deleted_at is null
                 where lf.id = (a.action->>'link_field_id')::uuid
                   -- JSON null means created in this save. A missing key is a pre-existing linked row.
                   and (p_ctx->'old'->x.id::text) is distinct from 'null'::jsonb
                 order by l.o loop
        v_input := private.erp_auto_values(a, r, null, tr.id);
        v_cells := private.erp_auto_diff(tr, v_input->'cells');
        if v_cells = '{}'::jsonb then continue; end if;
        -- a row its own table calls finished is left alone (A29), unless the rule says otherwise (D23)
        if a.action->'finished' is distinct from 'true'::jsonb and tt.work #> '{finished,options}' ? (tr.cells->>(tt.work #>> '{finished,field_id}')) then
          v_stay := v_stay || jsonb_build_object('k','finished','value',private.erp_row_title(tr.id));
          continue;
        end if;
        v_names := v_names || jsonb_build_array(private.erp_row_title(tr.id));
        v_notes := v_input->'notes';
        v_jobs := v_jobs || jsonb_build_object('op','update','rule',a.id,'version',a.version,'source',r.id,'target',tt.id,
          'row',tr.id,'cells',v_cells,'notes',v_notes);
      end loop;
      v_notes := v_notes || v_stay;
      -- nothing is asked, so the save's answer says which rows stayed (D24)
      if v_names = '[]'::jsonb and v_stay <> '[]'::jsonb then
        v_skipped := v_skipped || jsonb_build_object('target',private.erp_auto_named(tt.name_fa,tt.name_en),
          'names',(select jsonb_agg(x->'value') from jsonb_array_elements(v_stay) x));
      end if;
    else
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
    end if;
    if v_names = '[]'::jsonb then continue; end if;
    v_ask := v_ask or a.ask;
    select * into strict tf from public.erp_fields where id = (a.trigger->>'field_id')::uuid;
    if private.erp_auto_moment(a.trigger->'values') then v_opt := null;
    elsif tf.type = 'checkbox' then v_opt := ev.trigger_value;
    else
      select private.erp_auto_named(o->>'name_fa',o->>'name_en') into v_opt
        from jsonb_array_elements(tf.config->'options') o where o->'id' = ev.trigger_value;
    end if;
    v_public := v_public || jsonb_build_object(
      'op',a.kind,'rule',private.erp_auto_named(a.name_fa,a.name_en),'why',case when ev.reached then 'reached' else 'names' end,
      'source',jsonb_build_object('table',private.erp_auto_named(st.name_fa,st.name_en),
        'auto_no',r.auto_no,'title',private.erp_row_title(r.id)),
      'trigger',jsonb_build_object('field',private.erp_auto_named(tf.name_fa,tf.name_en),'value',v_opt)
        || case when private.erp_auto_moment(a.trigger->'values') then jsonb_build_object('on',a.trigger->'values') else '{}'::jsonb end,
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
    if item->>'op' = 'update' then
      perform private.erp_row_save(x.id, x.version, t.schema_version, item->'cells', null)
        from public.erp_rows x join public.erp_tables t on t.id = x.table_id where x.id = (item->>'row')::uuid;
      perform set_config('erp.automation_id','',true);
      select * into strict v_row from public.erp_rows where id = (item->>'row')::uuid;
      v_updated := v_updated || jsonb_build_object('id',v_row.id,'table_id',v_target,
        'title',private.erp_row_title(v_row.id),'auto_no',v_row.auto_no,
        'p',v_row.cells->(select t.primary_field_id::text from public.erp_tables t where t.id = v_target));
      continue;
    end if;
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
  return case when v_created <> '[]'::jsonb then jsonb_build_object('created',v_created) else '{}'::jsonb end
      || case when v_updated <> '[]'::jsonb then jsonb_build_object('updated',v_updated) else '{}'::jsonb end
      || case when v_skipped <> '[]'::jsonb then jsonb_build_object('skipped',v_skipped) else '{}'::jsonb end;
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

CREATE OR REPLACE FUNCTION public.app_erp_set_primary(p_table uuid, p_field uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
  -- Rule saves also lock the target table. A conflict rolls the primary change back.
  if v_f.type = 'text' then
    perform private.erp_automation_check(a.id, true)
      from public.erp_automations a
     where a.company_id = v_co and a.active and a.kind = 'create' and a.action->>'target_table_id' = p_table::text;
  end if;
  perform private.erp_log('table', p_table, p_table, null, null, 'update', v_ver,
    jsonb_build_object('primary_field_id', v_old), jsonb_build_object('primary_field_id', p_field), null);
end; $$;

-- Calendar date ranges must be applied before pagination. Older clients omit the optional filter.
CREATE OR REPLACE FUNCTION public.app_erp_rows(p_table uuid, p_query jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
  -- Apply the month after the user's entire filter, including OR or all 20 conditions.
  if q ? 'calendar' then
    v_where := format('(%s) and (%s)', v_where, private.erp_query_where(p_table, q->'calendar'));
  end if;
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
