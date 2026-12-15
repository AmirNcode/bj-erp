-- FR-104: Province and City field types, the shared city list for ERP, Default values for lists / Yes-no.
-- Add-only: the running app keeps working until the swap.

create or replace function public.app_sales_save_city(p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_company uuid := private.sales_company(); v_id uuid;
begin
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'sales: invalid input' using errcode = '22023'; end if;
  v_id := private.sales_uuid(p->>'id');
  if nullif(p->>'id', '') is not null and v_id is null then raise exception 'sales: invalid input' using errcode = '22023'; end if;
  if v_id is null and not (private.sales_can('sales_customers') or private.sales_can('sales_settings')) then
    raise exception 'sales: not allowed' using errcode = '42501';
  end if;
  if v_id is not null and not private.sales_can('sales_settings') then
    raise exception 'sales: not allowed' using errcode = '42501';
  end if;
  return private.sales_city_save(v_company, p);
end $$;


-- The body after the permission checks: used by the old Sales screens and by ERP Settings > Cities.
create or replace function private.sales_city_save(p_company uuid, p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_company uuid := p_company; v_id uuid; v_fa text; v_en text; v_key text; v_prov text;
  v_other uuid; v_row public.sales_cities; v_before jsonb := '{}'; v_after jsonb; v_changes jsonb;
begin
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'sales: invalid input' using errcode = '22023'; end if;
  v_id := private.sales_uuid(p->>'id');
  if nullif(p->>'id', '') is not null and v_id is null then raise exception 'sales: invalid input' using errcode = '22023'; end if;
  v_fa := private.sales_clean(p->>'name_fa'); v_en := private.sales_clean(p->>'name_en');
  v_key := private.sales_name_key(v_fa);
  if v_id is null then
    v_prov := nullif(p->>'province_code', '');
  else
    select province_code into v_prov from public.sales_cities where id = v_id and company_id = v_company;
    if not found then raise exception 'sales: not found' using errcode = 'P0002'; end if;
  end if;
  if v_fa is null or v_key = '' or v_prov is null
     or not exists (select 1 from public.iran_provinces where code = v_prov) then
    raise exception 'sales: invalid input' using errcode = '22023';
  end if;
  perform private.sales_customer_lock(v_company);
  select id into v_other from public.sales_cities
   where company_id = v_company and province_code = v_prov and name_key = v_key and id is distinct from v_id;
  if v_other is not null then
    raise exception 'sales: duplicate name' using errcode = '23505',
      hint = (select jsonb_build_object('id', id, 'name', name_fa, 'name_en', name_en)::text
                from public.sales_cities where id = v_other);
  end if;
  if v_id is not null then
    select to_jsonb(x) - array['company_id', 'id', 'name_key', 'created_by', 'created_at'] into v_before
      from public.sales_cities x where x.id = v_id;
  end if;
  begin
    if v_id is null then
      insert into public.sales_cities (company_id, province_code, name_fa, name_key, name_en, created_by)
        values (v_company, v_prov, v_fa, v_key, v_en, auth.uid()) returning * into v_row;
    else
      update public.sales_cities set name_fa = v_fa, name_key = v_key, name_en = v_en,
          active = coalesce((p->>'active')::boolean, active)
       where id = v_id returning * into v_row;
    end if;
  exception when check_violation or not_null_violation or invalid_text_representation then
    raise exception 'sales: invalid input' using errcode = '22023';
  end;
  v_after := to_jsonb(v_row) - array['company_id', 'id', 'name_key', 'created_by', 'created_at'];
  v_changes := private.sales_diff(v_before, v_after);
  if v_id is null or v_changes <> '[]'::jsonb then
    perform private.sales_log(v_company, 'settings', v_row.id, v_row.name_fa, 'city',
      jsonb_build_object('op', private.sales_list_op(v_id is null, v_before, v_after), 'name', v_row.name_fa,
                         'name_en', v_row.name_en, 'province_code', v_row.province_code, 'changes', v_changes));
  end if;
  return to_jsonb(v_row) - array['company_id', 'name_key', 'created_by'];
end $$;


create or replace function private.erp_field_config(p_type text, p_in jsonb, p_old jsonb, p_table uuid, p_self uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_src jsonb := coalesce(p_in, p_old, '{}'::jsonb);
  v_dec numeric; v_cur uuid; v_show jsonb;
  v_opts jsonb[] := '{}'; v_old jsonb; e jsonb; v_id text; v_fa text; v_en text; v_color text; v_act jsonb;
  v_ids text[] := '{}'; v_fas text[] := '{}'; v_ens text[] := '{}'; v_n int := 0; v_i int := 0;
  v_lf public.erp_fields; v_tf public.erp_fields; v_cf public.erp_fields; v_tt uuid; v_fn text; v_cond jsonb; v_conds jsonb;
  v_names text[]; v_ast jsonb; v_chk jsonb; v_tk text; v_pf public.erp_fields; v_def jsonb; v_dids text[];
begin
  if p_type = 'province' then
    return '{}'::jsonb;
  elsif p_type = 'city' then
    -- follows one active Province field of the same table; it may change only while no row holds a city
    v_show := coalesce(case when p_in is not null and p_in ? 'province_field_id' and jsonb_typeof(p_in->'province_field_id') <> 'null'
                            then p_in->'province_field_id' end, p_old->'province_field_id');
    if jsonb_typeof(v_show) is distinct from 'string'
       or lower(v_show #>> '{}') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      perform private.erp_invalid('bad_value', p_self); end if;
    select * into v_pf from public.erp_fields f
     where f.id = (v_show #>> '{}')::uuid and f.table_id = p_table and f.type = 'province' and f.active;
    if not found then perform private.erp_invalid('bad_value', p_self); end if;
    if p_old is not null and p_old->>'province_field_id' is distinct from v_pf.id::text then
      select count(*)::int into v_n from public.erp_rows x
       where x.table_id = p_table and x.deleted_at is null and x.cells ? p_self::text;
      if v_n > 0 then perform private.erp_invalid('province_locked', p_self, v_n); end if;
    end if;
    return jsonb_build_object('province_field_id', v_pf.id);
  elsif p_type = 'formula' then
    -- the tree comes from the new config, else the old one; kind / currency / reads are derived, never taken from the client
    v_ast := case when p_in is not null and jsonb_typeof(p_in->'ast') is distinct from 'null' and p_in ? 'ast'
                  then p_in->'ast' else p_old->'ast' end;
    if jsonb_typeof(v_ast) is distinct from 'object' then
      perform private.erp_invalid('bad_formula', p_self, null, array['bad_node']); end if;
    v_src := coalesce(case when p_in is not null and p_in ? 'decimals' and jsonb_typeof(p_in->'decimals') <> 'null'
                           then p_in->'decimals' end, p_old->'decimals', '0'::jsonb);
    if jsonb_typeof(v_src) <> 'number' then perform private.erp_invalid('bad_value', p_self); end if;
    v_dec := (v_src #>> '{}')::numeric;
    if v_dec <> trunc(v_dec) or v_dec < 0 or v_dec > 4 then perform private.erp_invalid('bad_value', p_self); end if;
    v_show := coalesce(case when p_in is not null and p_in ? 'show_rial' and jsonb_typeof(p_in->'show_rial') <> 'null'
                            then p_in->'show_rial' end, p_old->'show_rial', 'false'::jsonb);
    if jsonb_typeof(v_show) <> 'boolean' then perform private.erp_invalid('bad_value', p_self); end if;
    v_chk := private.erp_formula_check(p_table, p_self, v_ast);
    -- an edit that changes kind or currency while something reads this formula would break it (F11)
    if p_old is not null and (v_chk->>'kind' is distinct from p_old->>'kind'
        or v_chk->>'currency_field_id' is distinct from p_old->>'currency_field_id') then
      v_names := private.erp_field_users(array[p_self]);
      if v_names is not null then
        perform private.erp_invalid('in_use', p_self, array_length(v_names, 1), v_names); end if;
    end if;
    return jsonb_build_object('ast', v_ast, 'decimals', v_dec::int, 'show_rial', v_show, 'kind', v_chk->>'kind',
      'reads', v_chk->'reads') || case when v_chk ? 'currency_field_id'
        then jsonb_build_object('currency_field_id', v_chk->'currency_field_id') else '{}'::jsonb end;
  elsif p_type = 'percent' then
    v_show := coalesce(case when p_in is not null and p_in ? 'decimals' and jsonb_typeof(p_in->'decimals') <> 'null' then p_in->'decimals' end,
                       p_old->'decimals', '0'::jsonb);
    if jsonb_typeof(v_show) <> 'number' then perform private.erp_invalid('bad_value', p_self); end if;
    v_dec := (v_show #>> '{}')::numeric;
    if v_dec <> trunc(v_dec) or v_dec < 0 or v_dec > 2 then perform private.erp_invalid('bad_value', p_self); end if;
    return jsonb_build_object('decimals', v_dec::int);
  elsif p_type = 'rating' then
    v_show := coalesce(case when p_in is not null and p_in ? 'max' and jsonb_typeof(p_in->'max') <> 'null' then p_in->'max' end,
                       p_old->'max', '5'::jsonb);
    if jsonb_typeof(v_show) <> 'number' then perform private.erp_invalid('bad_value', p_self); end if;
    v_dec := (v_show #>> '{}')::numeric;
    if v_dec <> trunc(v_dec) or v_dec < 3 or v_dec > 10 then perform private.erp_invalid('bad_value', p_self); end if;
    if p_old is not null and v_dec < coalesce((p_old->>'max')::numeric, 5) then
      select count(*)::int into v_n from public.erp_rows x
       where x.table_id = p_table and x.deleted_at is null and jsonb_typeof(x.cells -> p_self::text) = 'number'
         and (x.cells ->> p_self::text)::numeric > v_dec;
      if v_n > 0 then
        raise exception 'erp: invalid input' using errcode = '22023', detail = jsonb_strip_nulls(jsonb_build_object(
          'reason', 'rating_above_max', 'field_id', p_self, 'count', v_n, 'max', v_dec::int))::text;
      end if;
    end if;
    return jsonb_build_object('max', v_dec::int);
  elsif p_type in ('number','money') then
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
    -- an active formula reads this money field with its currency (F11): the currency field cannot change under it
    if p_old is not null and v_cur is distinct from nullif(p_old->>'currency_field_id', '')::uuid then
      select array_agg(coalesce(t.name_fa, t.name_en) || ' › ' || coalesce(f.name_fa, f.name_en) order by coalesce(t.name_fa, t.name_en) collate "C", f.id) into v_names
        from public.erp_fields f join public.erp_tables t on t.id = f.table_id
       where f.company_id = private.erp_company() and f.active and f.type = 'formula'
         and jsonb_typeof(f.config->'reads') = 'array' and f.config->'reads' ? p_self::text;
      if v_names is not null then
        perform private.erp_invalid('in_use', p_self, array_length(v_names, 1), v_names); end if;
    end if;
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
    -- the default: from p_in when sent (key absent = none), else from p_old; null / '' / [] / false = none
    v_def := case when p_in is not null then p_in->'default' else p_old->'default' end;
    if v_def is null or v_def in ('null'::jsonb, '""'::jsonb, '[]'::jsonb, 'false'::jsonb) then
      v_def := null;
    else
      if p_type = 'single_select' then
        if jsonb_typeof(v_def) <> 'string' then perform private.erp_invalid('bad_value', p_self); end if;
        v_dids := array[v_def #>> '{}'];
      else
        if jsonb_typeof(v_def) <> 'array'
           or exists (select 1 from jsonb_array_elements(v_def) x where jsonb_typeof(x) <> 'string') then
          perform private.erp_invalid('bad_value', p_self); end if;
        select coalesce(array_agg(g.x order by g.mn), '{}') into v_dids
          from (select t.x, min(t.o) as mn from jsonb_array_elements_text(v_def) with ordinality t(x, o) group by t.x) g;
      end if;
      if exists (select 1 from unnest(v_dids) as d(oid)
                  where not exists (select 1 from unnest(v_opts) as o where o->>'id' = d.oid and (o->>'active')::boolean)) then
        perform private.erp_invalid('bad_option', p_self); end if;
      v_def := case when p_type = 'single_select' then to_jsonb(v_dids[1]) else to_jsonb(v_dids) end;
    end if;
    return jsonb_build_object('options', to_jsonb(v_opts))
      || case when v_def is not null then jsonb_build_object('default', v_def) else '{}'::jsonb end;

  elsif p_type = 'checkbox' then
    v_def := case when p_in is not null then p_in->'default' else p_old->'default' end;
    if v_def is null or v_def in ('null'::jsonb, '""'::jsonb, '[]'::jsonb, 'false'::jsonb) then return '{}'::jsonb; end if;
    if v_def <> 'true'::jsonb then perform private.erp_invalid('bad_value', p_self); end if;
    return jsonb_build_object('default', true);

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
                        'checkbox','person','auto_number','formula','email','url','phone','percent','duration','rating','province','city',
                        'created_at','created_by','updated_at','updated_by');
      if not found then perform private.erp_invalid('link_target', p_self); end if;
      -- a formula target counts as its result kind (number / money / date)
      v_tk := case when v_tf.type = 'formula' then v_tf.config->>'kind' else v_tf.type end;
      if (v_fn = 'sum' and v_tk not in ('number', 'money', 'percent', 'duration', 'rating'))
         or (v_fn = 'avg' and v_tk not in ('number', 'percent', 'duration', 'rating'))
         or (v_fn in ('min', 'max') and v_tk not in ('number', 'date', 'auto_number', 'percent', 'duration', 'rating',
                                                     'created_at', 'updated_at')) then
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
      v_dec := case when v_fn = 'avg' then (case v_tk when 'rating' then 1 when 'duration' then 0
                                                      when 'percent' then coalesce((v_tf.config->>'decimals')::int, 0) else 2 end)
                    when v_fn in ('sum', 'min', 'max') and v_tk in ('number', 'percent') then coalesce((v_tf.config->>'decimals')::int, 0)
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
                             'checkbox','person','auto_number','email','url','phone','percent','duration','rating','province','city',
                             'created_at','created_by','updated_at','updated_by') then
          perform private.erp_invalid('bad_query', p_self); end if;
      end loop;
      perform private.erp_query_where(v_tt, v_cond);
    else
      v_cond := null;
    end if;
    return jsonb_build_object('link_field_id', v_lf.id, 'fn', v_fn, 'decimals', v_dec::int)
      || case when v_tf.id is not null then jsonb_build_object('target_field_id', v_tf.id) else '{}'::jsonb end
      || case when v_cond is not null then jsonb_build_object('condition', v_cond) else '{}'::jsonb end;

  elsif p_type = 'person' then
    -- "several people" / "counts as assignment": a JSON boolean from p_in, else p_old, else false (old fields hold {})
    foreach v_id in array array['multiple', 'assign'] loop
      v_show := coalesce(case when p_in is not null and p_in ? v_id and jsonb_typeof(p_in->v_id) <> 'null' then p_in->v_id end,
                         p_old->v_id, 'false'::jsonb);
      if jsonb_typeof(v_show) <> 'boolean' then perform private.erp_invalid('bad_value', p_self); end if;
      v_opts := v_opts || jsonb_build_object(v_id, v_show);
    end loop;
    return v_opts[1] || v_opts[2];
  end if;
  return '{}'::jsonb;
end; $_$;


create or replace function private.erp_field_users(p_ids uuid[]) RETURNS text[]
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  with ids as (select coalesce(array_agg(v.fid::text), '{}'::text[]) as a from unnest(p_ids) as v(fid)),
  hits as (
    select coalesce(t.name_fa, t.name_en) || ' › ' || coalesce(f.name_fa, f.name_en) as nm, f.id
      from public.erp_fields f join public.erp_tables t on t.id = f.table_id, ids
     where f.company_id = private.erp_company() and f.active
       and ((f.type in ('lookup', 'rollup')
             and (f.config->>'link_field_id' = any(ids.a) or f.config->>'target_field_id' = any(ids.a)
                  or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                                     then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                              where c->>'field' = any(ids.a))))
            or (f.type = 'formula' and jsonb_typeof(f.config->'reads') = 'array' and f.config->'reads' ?| ids.a)
            or (f.type = 'city' and f.config->>'province_field_id' = any(ids.a))))
  select array_agg(h.nm order by h.nm collate "C", h.id) from hits h;
$$;


create or replace function private.erp_convert_cell(p_from text, p_to text, p_cell jsonb, p_from_cfg jsonb, p_dec integer, p_optmap jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_s text; v_n numeric; v_d date; v_y int; v_m int; v_dd int; v_len int; v_names text[] := '{}'; v_name text;
  e jsonb; v_out text; v_id text; v_start date; v_end date;
begin
  if p_cell is null or jsonb_typeof(p_cell) = 'null' then return null; end if;

  if p_to = 'text' then
    if p_from = 'long_text' then
      v_s := p_cell #>> '{}';
      if char_length(v_s) > 10000 or v_s ~ '[\r\n]' then return 'null'::jsonb; end if;
      return p_cell;
    elsif p_from in ('number', 'money', 'date', 'email', 'url', 'phone', 'rating') then
      v_out := p_cell #>> '{}';
    elsif p_from = 'percent' then
      v_out := trim_scale(round((p_cell #>> '{}')::numeric * 100, coalesce((p_from_cfg->>'decimals')::int, 0)))::text || '%';
    elsif p_from = 'duration' then
      v_n := (p_cell #>> '{}')::numeric;
      v_out := floor(v_n / 60)::bigint::text || ':' || lpad((v_n - floor(v_n / 60) * 60)::bigint::text, 2, '0');
    elsif p_from = 'province' then
      select coalesce(pv.name_fa, pv.name_en) into v_out from public.iran_provinces pv where pv.code = p_cell #>> '{}';
      if v_out is null then return 'null'::jsonb; end if;
    elsif p_from = 'city' then
      select coalesce(nullif(ct.name_fa, ''), ct.name_en) into v_out from public.sales_cities ct where ct.id::text = p_cell #>> '{}';
      if v_out is null then return 'null'::jsonb; end if;
    elsif p_from = 'checkbox' then
      v_out := '✓';
    elsif p_from = 'person' then
      if jsonb_typeof(p_cell) = 'array' then
        select string_agg(pr.full_name, '، ' order by x.o) into v_out
          from jsonb_array_elements_text(p_cell) with ordinality x(v, o)
          join public.profiles pr on pr.id::text = x.v;
      else
        select pr.full_name into v_out from public.profiles pr where pr.id = (p_cell #>> '{}')::uuid;
      end if;
      if v_out is null then return 'null'::jsonb; end if;
    elsif p_from = 'single_select' then
      select o->>'name_fa' into v_out from jsonb_array_elements(coalesce(p_from_cfg->'options', '[]'::jsonb)) o
       where o->>'id' = p_cell #>> '{}';
      if v_out is null then return 'null'::jsonb; end if;
    elsif p_from = 'multi_select' then
      for e in select x from jsonb_array_elements(p_cell) x loop
        select o->>'name_fa' into v_name from jsonb_array_elements(coalesce(p_from_cfg->'options', '[]'::jsonb)) o
         where o->>'id' = e #>> '{}';
        if v_name is null then return 'null'::jsonb; end if;
        v_names := v_names || v_name;
      end loop;
      v_out := array_to_string(v_names, '، ');
    else
      return 'null'::jsonb;
    end if;
    if v_out is null or char_length(v_out) > 10000 then return 'null'::jsonb; end if;
    if v_out = '' then return null; end if;
    return to_jsonb(v_out);

  elsif p_to = 'long_text' then
    return p_cell;

  elsif p_to = 'number' and p_from = 'text' then
    v_s := translate(btrim(p_cell #>> '{}'), '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789');
    v_s := replace(replace(replace(v_s, ',', ''), '٬', ''), '٫', '.');
    if char_length(v_s) > 40 or v_s !~ '^[+-]?[0-9]+(\.[0-9]+)?$' then return 'null'::jsonb; end if;
    v_n := v_s::numeric;
    if abs(v_n) >= 1e15 then return 'null'::jsonb; end if;
    return to_jsonb(trim_scale(round(v_n, p_dec)));

  elsif p_to = 'date' then
    v_s := translate(btrim(p_cell #>> '{}'), '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789');
    if v_s ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
      begin
        v_d := v_s::date;
      exception when others then return 'null'::jsonb; end;
      if to_char(v_d, 'YYYY-MM-DD') <> v_s then return 'null'::jsonb; end if;
      return to_jsonb(v_s);
    elsif v_s ~ '^[0-9]{4}/[0-9]{1,2}/[0-9]{1,2}$' then
      v_y := split_part(v_s, '/', 1)::int; v_m := split_part(v_s, '/', 2)::int; v_dd := split_part(v_s, '/', 3)::int;
      select jm.gregorian_start, jm.gregorian_end into v_start, v_end from public.jalali_months jm
       where jm.jalali_year = v_y and jm.jalali_month = v_m;
      if not found or v_dd < 1 or v_dd > (v_end - v_start + 1) then return 'null'::jsonb; end if;
      return to_jsonb(to_char(v_start + (v_dd - 1), 'YYYY-MM-DD'));
    end if;
    return 'null'::jsonb;

  elsif p_to = 'single_select' and p_from = 'text' then
    v_id := p_optmap ->> private.erp_name_key(p_cell #>> '{}');
    if v_id is null then return 'null'::jsonb; end if;
    return to_jsonb(v_id);

  elsif p_to = 'multi_select' and p_from = 'single_select' then
    return jsonb_build_array(p_cell);

  elsif p_to = 'single_select' and p_from = 'multi_select' then
    if jsonb_array_length(p_cell) > 1 then return 'null'::jsonb; end if;
    return p_cell -> 0;

  elsif p_to in ('email', 'url', 'phone') and p_from = 'text' then
    v_out := private.erp_tidy(p_to, p_cell #>> '{}');
    if v_out is null then return 'null'::jsonb; end if;
    return to_jsonb(v_out);

  elsif p_to = 'percent' and p_from = 'number' then
    return to_jsonb(trim_scale(round((p_cell #>> '{}')::numeric / 100, 6)));

  elsif p_to = 'number' and p_from = 'percent' then
    v_n := (p_cell #>> '{}')::numeric * 100;
    if abs(v_n) >= 1e15 then return 'null'::jsonb; end if;
    return to_jsonb(trim_scale(round(v_n, p_dec)));

  elsif p_to = 'rating' and p_from = 'number' then
    -- p_dec carries the new max for a rating target
    v_n := (p_cell #>> '{}')::numeric;
    if v_n <> trunc(v_n) or v_n < 1 or v_n > p_dec then return 'null'::jsonb; end if;
    return to_jsonb(v_n::bigint);

  elsif p_to in ('money', 'number') and p_from in ('number', 'money') then
    return p_cell;
  end if;
  return 'null'::jsonb;
end; $_$;


create or replace function public.app_erp_bootstrap() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_build boolean; v_mods jsonb; v_tabs jsonb; v_cur jsonb; v_forms jsonb;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_build := private.erp_can_build();
  select coalesce(jsonb_agg(t.j order by t.position, t.created_at, t.id), '[]'::jsonb) into v_tabs
    from (select x.id, x.position, x.created_at,
                 private.erp_table_json(x.id)
                   || jsonb_build_object('access', case when private.erp_can(x.id, 'edit') then 'edit'
                                                        when private.erp_can(x.id, 'form') then 'form' else 'view' end) as j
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
   where f.company_id = v_co and (v_build or (f.active and private.erp_can(f.table_id, 'form')));
  return jsonb_build_object('caps', jsonb_build_object('build', v_build), 'me', auth.uid(),
    'modules', v_mods, 'tables', v_tabs, 'currencies', v_cur, 'forms', v_forms,
    'places', case when exists (select 1 from public.erp_fields f where f.company_id = v_co and f.type in ('province', 'city'))
                   then private.erp_places(v_co) else null end);
end; $$;


create or replace function public.app_erp_save_field(p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_table uuid; v_tbl public.erp_tables; v_id uuid;
  v_old public.erp_fields; v_exists boolean; v_type text; v_fa text; v_en text; v_cfg jsonb; v_active boolean;
  v_kfa text; v_ken text; v_ver int; v_back bigint; v_oldj jsonb; v_new jsonb;
  v_peek public.erp_fields; v_other uuid; v_tgt public.erp_tables; v_rid uuid; v_rfa text; v_ren text; v_i int;
  v_rver int; v_n int; v_mult jsonb; v_lid text; v_rnew jsonb;
  v_to_multi boolean; v_row record; v_cellnew jsonb;
  v_has_next boolean := false; v_nn numeric; v_nmax bigint; v_oldnext bigint; v_start numeric := 1; v_nw jsonb; v_ow jsonb;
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
      if v_type in ('created_at', 'created_by', 'updated_at', 'updated_by') then
        perform private.erp_invalid('automatic_column', v_id); end if;
      if v_type is null or v_type not in ('text','long_text','number','money','currency','date','single_select',
          'multi_select','checkbox','person','auto_number','link','lookup','rollup','formula',
          'email','url','phone','percent','duration','rating','province','city') then
        perform private.erp_invalid('bad_value'); end if;
    end if;
    v_fa := case when p ? 'name_fa' then nullif(btrim(coalesce(p->>'name_fa', '')), '') else v_old.name_fa end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    if v_en is null then perform private.erp_invalid('name_required', v_id); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80 then perform private.erp_invalid('too_long', v_id); end if;
    v_active := case when v_exists then v_old.active else true end;
    if v_active then
      v_kfa := nullif(private.erp_name_key(v_fa), ''); v_ken := nullif(private.erp_name_key(v_en), '');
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
      if (select count(*) from public.erp_fields where table_id = v_table
            and type not in ('created_at','created_by','updated_at','updated_by')) >= 200
         or (select count(*) from public.erp_fields where table_id = v_other
               and type not in ('created_at','created_by','updated_at','updated_by')) >= 200 then
        perform private.erp_invalid('too_many_fields', v_id); end if;
      v_rid := coalesce(nullif(p->>'reverse_id', '')::uuid, gen_random_uuid());
      v_rfa := v_tbl.name_fa; v_ren := v_tbl.name_en; v_i := 1;
      loop
        exit when not exists (select 1 from public.erp_fields f
                               where f.table_id = v_other and f.active
                                 and (private.erp_name_key(f.name_fa) in (nullif(private.erp_name_key(v_rfa), ''), nullif(private.erp_name_key(v_ren), ''))
                                      or private.erp_name_key(f.name_en) in (nullif(private.erp_name_key(v_rfa), ''), nullif(private.erp_name_key(v_ren), ''))));
        v_i := v_i + 1;
        v_rfa := case when v_tbl.name_fa is null then null
                      else left(v_tbl.name_fa, 80 - char_length(' ' || v_i)) || ' ' || v_i end;
        v_ren := left(v_tbl.name_en, 80 - char_length(' ' || v_i)) || ' ' || v_i;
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

    -- the first Province / City field of a company whose city list was never seeded seeds it (as Sales does)
    if not v_exists and v_type in ('province', 'city') then perform private.erp_places_seed(v_co); end if;
    v_cfg := private.erp_field_config(v_type, case when jsonb_typeof(p->'config') = 'object' then p->'config' end,
      case when v_exists then v_old.config end, v_table, v_id);
    -- ---- Next number (existing auto_number only) / Start number (on create); neither is stored in config
    v_has_next := coalesce(jsonb_typeof(p->'config') = 'object' and p->'config' ? 'next_number', false);
    if v_has_next then
      if not v_exists or v_type <> 'auto_number' or jsonb_typeof(p->'config'->'next_number') is distinct from 'number' then
        perform private.erp_invalid('bad_value', v_id); end if;
      v_nn := (p->'config'->>'next_number')::numeric;
      if v_nn <> trunc(v_nn) or v_nn < 1 or v_nn > 999999999 then perform private.erp_invalid('bad_value', v_id); end if;
      select coalesce(max(r.auto_no), 0) into v_nmax from public.erp_rows r where r.table_id = v_table;
      if v_nn <= v_nmax then
        raise exception 'erp: invalid input' using errcode = '22023', detail = jsonb_strip_nulls(jsonb_build_object(
          'reason', 'next_number_low', 'field_id', v_id, 'max', v_nmax))::text;
      end if;
      v_oldnext := v_tbl.auto_seq + 1;
      update public.erp_tables set auto_seq = v_nn - 1 where id = v_table;
    end if;
    if v_type = 'auto_number' and not v_exists and jsonb_typeof(p->'config') = 'object' and p->'config' ? 'start_number'
       and jsonb_typeof(p->'config'->'start_number') <> 'null' then
      if jsonb_typeof(p->'config'->'start_number') <> 'number' then perform private.erp_invalid('bad_value', v_id); end if;
      v_start := (p->'config'->>'start_number')::numeric;
      if v_start <> trunc(v_start) or v_start < 1 or v_start > 999999999 then perform private.erp_invalid('bad_value', v_id); end if;
    end if;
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
    -- ---- edit a person field: switching "several people" rewrites every cell (string <-> one-item array)
    if v_type = 'person' and v_exists
       and coalesce(v_old.config->>'multiple', 'false') is distinct from coalesce(v_cfg->>'multiple', 'false') then
      v_to_multi := v_cfg->>'multiple' = 'true';
      perform 1 from (select x.id from public.erp_rows x
                       where x.table_id = v_table and x.deleted_at is null and x.cells ? v_id::text
                       order by x.id for update) l;
      if not v_to_multi then
        select count(*) into v_n from public.erp_rows x
         where x.table_id = v_table and x.deleted_at is null and jsonb_typeof(x.cells -> v_id::text) = 'array'
           and jsonb_array_length(x.cells -> v_id::text) > 1;
        if v_n > 0 then perform private.erp_invalid('person_single', v_id, v_n); end if;
        if exists (select 1 from public.erp_fields f
                    where f.company_id = v_co and f.active and f.type = 'rollup'
                      and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                                          then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                                   where c->>'field' = v_id::text and c->>'op' = 'all_of')) then
          perform private.erp_invalid('in_use', v_id, null, (
            select array_agg(coalesce(t.name_fa, t.name_en) || ' › ' || coalesce(f.name_fa, f.name_en) order by coalesce(t.name_fa, t.name_en) collate "C", f.id)
              from public.erp_fields f join public.erp_tables t on t.id = f.table_id
             where f.company_id = v_co and f.active and f.type = 'rollup'
               and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                                   then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                            where c->>'field' = v_id::text and c->>'op' = 'all_of')));
        end if;
      end if;
      for v_row in select x.id, x.cells -> v_id::text as cell, x.version from public.erp_rows x
                    where x.table_id = v_table and x.deleted_at is null
                      and jsonb_typeof(x.cells -> v_id::text) = (case when v_to_multi then 'string' else 'array' end)
                    order by x.created_at, x.id loop
        v_cellnew := case when v_to_multi then jsonb_build_array(v_row.cell) else v_row.cell -> 0 end;
        update public.erp_rows set cells = jsonb_set(cells, array[v_id::text], v_cellnew), version = version + 1
          where id = v_row.id;
        perform private.erp_log('row', v_row.id, v_table, v_row.id, v_id, 'update', v_row.version + 1,
          v_row.cell, v_cellnew, v_op);
      end loop;
    end if;
    if not v_exists then
      if (select count(*) from public.erp_fields where table_id = v_table
            and type not in ('created_at','created_by','updated_at','updated_by')) >= 200 then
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
        update public.erp_rows r set auto_no = v_start - 1 + n.rn from n where r.id = n.id;
        get diagnostics v_back = row_count;
        update public.erp_tables set auto_seq = v_start - 1 + v_back where id = v_table;
      end if;
    else
      v_oldj := private.erp_field_json(v_id);
      update public.erp_fields set name_fa = v_fa, name_en = v_en, config = v_cfg, updated_at = now(),
        updated_by = auth.uid() where id = v_id;
    end if;
    update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
      where id = v_table returning schema_version into v_ver;
    v_new := private.erp_field_json(v_id);
    v_nw := v_new || case when v_back is not null then jsonb_build_object('backfilled', v_back) else '{}'::jsonb end
                  || case when v_has_next then jsonb_build_object('next_number', v_nn) else '{}'::jsonb end;
    v_ow := case when v_has_next then v_oldj || jsonb_build_object('next_number', v_oldnext) else v_oldj end;
    perform private.erp_log('field', v_id, v_table, null, v_id, case when v_exists then 'update' else 'create' end, v_ver,
      v_ow, v_nw, v_op);
    perform private.erp_op_put(v_op, 'save_field', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;


create or replace function public.app_erp_change_type(p_field uuid, p_type text, p_config jsonb, p_dry_run boolean) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_fields; v_tbl public.erp_tables; v_ok boolean; v_cfg jsonb;
  v_in jsonb; v_dec int := 0; v_map jsonb := '{}'; v_opts jsonb := '[]'; v_n int := 0; v_s text; v_k text;
  r record; v_new jsonb; v_good int := 0; v_bad int := 0; v_fail jsonb := '[]'; v_changes jsonb := '[]'; e jsonb;
  v_ver int; v_rv int; v_fid text; v_names text[]; v_reason text;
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
    if v_f.type in ('created_at', 'created_by', 'updated_at', 'updated_by')
       or p_type in ('created_at', 'created_by', 'updated_at', 'updated_by') then
      perform private.erp_invalid('automatic_column', p_field); end if;
    -- links, lookups and rollups never change type, to or from (C5); a field a lookup / rollup reads keeps its type
    if v_f.type in ('link', 'lookup', 'rollup', 'formula') or p_type in ('link', 'lookup', 'rollup', 'formula') then
      perform private.erp_invalid('type_unsupported', p_field); end if;
    v_names := private.erp_field_users(array[p_field]);
    if v_names is not null then perform private.erp_invalid('in_use', p_field, array_length(v_names, 1), v_names); end if;
    if p_type is null or p_type not in ('text','long_text','number','money','currency','date','single_select',
        'multi_select','checkbox','person','auto_number','email','url','phone','percent','duration','rating',
        'province','city') then
      perform private.erp_invalid('bad_value', p_field); end if;
    if p_config is not null and jsonb_typeof(p_config) not in ('object', 'null') then
      perform private.erp_invalid('bad_value', p_field); end if;
    v_in := case when jsonb_typeof(p_config) = 'object' then p_config end;
    v_fid := p_field::text;

    v_ok := case
      when v_f.type in ('currency', 'auto_number') or p_type in ('currency', 'auto_number') then false
      when p_type = v_f.type then false
      when p_type = 'text' then true
      when p_type in ('long_text', 'date') then v_f.type = 'text'
      when p_type in ('email', 'url', 'phone') then v_f.type = 'text'
      when p_type in ('percent', 'rating') then v_f.type = 'number'
      when p_type = 'number' then v_f.type in ('text', 'money', 'percent')
      when p_type = 'money' then v_f.type = 'number'
      when p_type = 'single_select' then v_f.type in ('text', 'multi_select')
      when p_type = 'multi_select' then v_f.type = 'single_select'
      else false end;
    if not v_ok then perform private.erp_invalid('type_unsupported', p_field); end if;
    if v_tbl.primary_field_id = p_field and p_type not in ('text', 'number', 'date') then
      perform private.erp_invalid('primary_type', p_field); end if;

    -- the new config
    if p_type in ('single_select', 'multi_select') and v_f.type in ('single_select', 'multi_select') then
      v_cfg := v_f.config - 'default';
      -- the default follows: one id -> a one-item list; a list of exactly one id -> that id; several ids -> dropped
      if p_type = 'multi_select' and jsonb_typeof(v_f.config->'default') = 'string' then
        v_cfg := v_cfg || jsonb_build_object('default', jsonb_build_array(v_f.config->'default'));
      elsif p_type = 'single_select' and jsonb_typeof(v_f.config->'default') = 'array'
            and jsonb_array_length(v_f.config->'default') = 1 then
        v_cfg := v_cfg || jsonb_build_object('default', v_f.config->'default'->0);
      end if;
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
    elsif p_type in ('percent', 'rating') then
      v_cfg := private.erp_field_config(p_type, v_in, null, v_tbl.id, p_field);
    else
      v_cfg := private.erp_field_config(p_type, null, null, v_tbl.id, p_field);
    end if;
    if p_type in ('number', 'percent') then v_dec := coalesce((v_cfg ->> 'decimals')::int, 0); end if;
    -- a rating target carries its max in v_dec (erp_convert_cell)
    if p_type = 'rating' then v_dec := (v_cfg ->> 'max')::int; end if;
    v_reason := case
      when p_type in ('email', 'url', 'phone', 'percent', 'rating') then 'bad_' || p_type
      when p_type = 'number' and v_f.type = 'text' then 'not_number'
      when p_type = 'date' then 'not_date'
      when p_type = 'text' and v_f.type = 'long_text' then 'too_long'
      when p_type = 'single_select' and v_f.type = 'text' then 'no_option'
      when p_type = 'single_select' and v_f.type = 'multi_select' then 'several_options'
      else 'not_convertible' end;

    -- convert (rows locked in id order, after the table row)
    perform 1 from (select x.id from public.erp_rows x where x.table_id = v_tbl.id and x.deleted_at is null
                     order by x.id for update) l;
    for r in select x.id, x.cells -> v_fid as cell from public.erp_rows x
              where x.table_id = v_tbl.id and x.deleted_at is null and x.cells ? v_fid
              order by x.created_at, x.id loop
      v_new := private.erp_convert_cell(v_f.type, p_type, r.cell, v_f.config, v_dec, v_map);
      if v_new = 'null'::jsonb then
        v_bad := v_bad + 1;
        if v_bad <= 50 then v_fail := v_fail || jsonb_build_array(jsonb_build_object('row_id', r.id, 'value', r.cell,
          'name', private.erp_row_title(r.id), 'reason', v_reason)); end if;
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
      update public.erp_rows set cells = cells || jsonb_build_object(v_fid, e -> 'n'), version = version + 1
        where id = (e ->> 'id')::uuid returning version into v_rv;
      perform private.erp_log('row', (e ->> 'id')::uuid, v_tbl.id, (e ->> 'id')::uuid, p_field, 'update', v_rv,
        e -> 'o', e -> 'n', null);
    end loop;
    return private.erp_field_json(p_field);
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;


create or replace function public.app_erp_retire_field(p_id uuid, p_active boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_table uuid; v_f public.erp_fields; v_t public.erp_tables; v_names text[];
  v_ver int; v_oldj jsonb; v_cur uuid;
  v_peek public.erp_fields; v_other uuid; v_rid uuid; v_r public.erp_fields; v_rt public.erp_tables; v_rver int;
  v_roldj jsonb; v_need uuid[]; v_chk jsonb; v_cfg jsonb;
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
  if v_f.type in ('created_at', 'created_by', 'updated_at', 'updated_by') then
    perform private.erp_invalid('automatic_column', p_id); end if;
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
                  and (private.erp_name_key(f.name_fa) in (nullif(private.erp_name_key(v_f.name_fa), ''), nullif(private.erp_name_key(v_f.name_en), ''))
                       or private.erp_name_key(f.name_en) in (nullif(private.erp_name_key(v_f.name_fa), ''), nullif(private.erp_name_key(v_f.name_en), '')))) then
        perform private.erp_invalid('name_taken', p_id); end if;
      if exists (select 1 from public.erp_fields f where f.table_id = v_other and f.active and f.id <> v_rid
                  and (private.erp_name_key(f.name_fa) in (nullif(private.erp_name_key(v_r.name_fa), ''), nullif(private.erp_name_key(v_r.name_en), ''))
                       or private.erp_name_key(f.name_en) in (nullif(private.erp_name_key(v_r.name_fa), ''), nullif(private.erp_name_key(v_r.name_en), '')))) then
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
      select array_agg(coalesce(m.name_fa, m.name_en) order by m.position, m.id) into v_names from public.erp_fields m
       where m.table_id = v_table and m.type = 'money' and m.active and m.config->>'currency_field_id' = p_id::text;
      -- a money formula counts its currency field too
      v_names := coalesce(v_names, '{}'::text[]) || coalesce((select array_agg(coalesce(m.name_fa, m.name_en) order by m.position, m.id)
        from public.erp_fields m where m.table_id = v_table and m.type = 'formula' and m.active
         and m.config->>'currency_field_id' = p_id::text), '{}'::text[]);
      if cardinality(v_names) = 0 then v_names := null; end if;
      if v_names is not null then perform private.erp_invalid('currency_in_use', p_id, array_length(v_names, 1), v_names); end if;
    end if;
    v_names := private.erp_field_users(array[p_id]);
    if v_names is not null then perform private.erp_invalid('in_use', p_id, array_length(v_names, 1), v_names); end if;
  else
    if exists (select 1 from public.erp_fields f where f.table_id = v_table and f.active and f.id <> p_id
                and (private.erp_name_key(f.name_fa) in (nullif(private.erp_name_key(v_f.name_fa), ''), nullif(private.erp_name_key(v_f.name_en), ''))
                     or private.erp_name_key(f.name_en) in (nullif(private.erp_name_key(v_f.name_fa), ''), nullif(private.erp_name_key(v_f.name_en), '')))) then
      perform private.erp_invalid('name_taken', p_id); end if;
    if v_f.type = 'money' then
      v_cur := (v_f.config->>'currency_field_id')::uuid;
      if not exists (select 1 from public.erp_fields c where c.id = v_cur and c.table_id = v_table
                        and c.type = 'currency' and c.active) then
        perform private.erp_invalid('bad_value', p_id); end if;
    end if;
    if v_f.type = 'city' then
      -- the Province field it follows must be active and still a Province field
      if not exists (select 1 from public.erp_fields pf where pf.id = (v_f.config->>'province_field_id')::uuid
                        and pf.table_id = v_table and pf.type = 'province' and pf.active) then
        perform private.erp_invalid('retired', p_id); end if;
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
      -- its formula target may have changed kind while it was retired: validate it again as on save
      perform private.erp_field_config(v_f.type, null, v_f.config, v_table, p_id);
    end if;
    if v_f.type = 'formula' then
      -- every field it reads must be active; then re-derive kind / currency / reads from today's fields
      if exists (select 1 from jsonb_array_elements_text(coalesce(v_f.config->'reads', '[]'::jsonb)) r
                  join public.erp_fields x on x.id = r::uuid where not x.active) then
        perform private.erp_invalid('retired', p_id); end if;
      v_chk := private.erp_formula_check(v_table, p_id, v_f.config->'ast');
      v_cfg := (v_f.config - 'currency_field_id') || jsonb_build_object('kind', v_chk->>'kind', 'reads', v_chk->'reads')
        || case when v_chk ? 'currency_field_id' then jsonb_build_object('currency_field_id', v_chk->'currency_field_id')
                else '{}'::jsonb end;
    end if;
  end if;
  v_oldj := private.erp_field_json(p_id);
  update public.erp_fields set active = p_active, config = coalesce(v_cfg, config), updated_at = now(), updated_by = auth.uid()
    where id = p_id;
  update public.erp_tables set schema_version = schema_version + 1, updated_at = now(), updated_by = auth.uid()
    where id = v_table returning schema_version into v_ver;
  perform private.erp_log('field', p_id, v_table, null, p_id, case when p_active then 'restore' else 'retire' end, v_ver,
    v_oldj, private.erp_field_json(p_id), null);
end; $$;




-- ---- the two new field types
alter table public.erp_fields drop constraint erp_fields_type_check;
alter table public.erp_fields add constraint erp_fields_type_check check (type = any (array['text', 'long_text', 'number',
  'money', 'currency', 'date', 'single_select', 'multi_select', 'checkbox', 'person', 'auto_number', 'link', 'lookup', 'rollup',
  'formula', 'email', 'url', 'phone', 'percent', 'duration', 'rating', 'created_at', 'created_by', 'updated_at', 'updated_by',
  'province', 'city']));


-- ---- places: the shared province / city lists
create or replace function private.erp_places(p_company uuid) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select jsonb_build_object(
    'provinces', coalesce((select jsonb_agg(jsonb_build_object('code', p.code, 'name_fa', p.name_fa, 'name_en', p.name_en)
                                            order by p.position, p.code) from public.iran_provinces p), '[]'::jsonb),
    'cities', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'province_code', c.province_code, 'name_fa', c.name_fa,
                                                            'name_en', c.name_en, 'active', c.active)
                                         order by c.name_fa collate "fa-IR-x-icu", c.id)
                          from public.sales_cities c where c.company_id = p_company), '[]'::jsonb));
$$;

-- Seeds the city list (and contractor categories) the way Sales does, only while the company has neither.
create or replace function private.erp_places_seed(p_company uuid) returns void
    language plpgsql security definer
    set search_path to ''
    as $$
begin
  if not exists (select 1 from public.sales_cities where company_id = p_company)
     and not exists (select 1 from public.sales_contractor_categories where company_id = p_company) then
    perform private.sales_seed_customer_lists(p_company);
  end if;
end $$;

create or replace function public.app_erp_places() returns jsonb
    language plpgsql stable security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company();
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  return private.erp_places(v_co);
end $$;

create or replace function public.app_erp_save_city(p jsonb) returns jsonb
    language plpgsql security definer
    set search_path to ''
    as $$
declare v_co uuid := private.erp_company(); v_fa text; v_en text; v_r jsonb; v_state text; v_msg text;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  v_fa := btrim(coalesce(p->>'name_fa', '')); v_en := btrim(coalesce(p->>'name_en', ''));
  if v_fa = '' then perform private.erp_invalid('name_required'); end if;
  if char_length(v_fa) > 80 or char_length(v_en) > 80 then perform private.erp_invalid('too_long'); end if;
  perform private.erp_places_seed(v_co);
  begin
    v_r := private.sales_city_save(v_co, p);
  exception
    when unique_violation then perform private.erp_invalid('city_exists');
    when others then
      get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text;
      if v_msg = 'sales: not found' then raise exception 'erp: not found' using errcode = 'P0002';
      elsif v_msg = 'sales: invalid input' then perform private.erp_invalid('bad_value');
      else raise; end if;
  end;
  return jsonb_build_object('id', v_r->'id', 'province_code', v_r->'province_code', 'name_fa', v_r->'name_fa',
    'name_en', v_r->'name_en', 'active', v_r->'active');
end $$;


revoke all on function private.sales_city_save(uuid, jsonb) from public, anon, authenticated;
revoke all on function private.erp_places(uuid) from public, anon, authenticated;
revoke all on function private.erp_places_seed(uuid) from public, anon, authenticated;
revoke all on function public.app_erp_places() from public, anon;
revoke all on function public.app_erp_save_city(jsonb) from public, anon;
grant execute on function public.app_erp_places() to authenticated;
grant execute on function public.app_erp_save_city(jsonb) to authenticated;
