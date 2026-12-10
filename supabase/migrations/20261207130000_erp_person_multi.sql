-- ERP tables engine (FR-102 g) Task 1: person fields with several people + "counts as assignment".
-- Each function below is the latest definition from schema.sql with the person changes only.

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

create or replace function private.erp_cell(p_field public.erp_fields, p_value jsonb, p_old jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_co uuid := private.erp_company(); v_t text := jsonb_typeof(p_value); v_s text; v_n numeric; v_dec int;
  v_d date; v_c uuid; v_r jsonb; v_out jsonb; e jsonb; v_id text; v_ids text[] := '{}'; v_p uuid;
  v_multi boolean; v_keep text[] := '{}';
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
    v_multi := coalesce((p_field.config->>'multiple')::boolean, false);
    if v_t not in ('string', 'array') then perform private.erp_invalid('bad_value', p_field.id); end if;
    -- people already in the old cell (either shape) stay even when they turned inactive
    if p_old is not null and jsonb_typeof(p_old) in ('string', 'array') then
      select coalesce(array_agg(x.v), '{}') into v_keep
        from jsonb_array_elements_text(case jsonb_typeof(p_old) when 'array' then p_old else jsonb_build_array(p_old) end) x(v);
    end if;
    if v_t = 'string' then
      v_ids := array[p_value #>> '{}'];
    else
      if exists (select 1 from jsonb_array_elements(p_value) x where jsonb_typeof(x) <> 'string') then
        perform private.erp_invalid('bad_value', p_field.id); end if;
      select coalesce(array_agg(x.v order by x.o), '{}') into v_ids
        from jsonb_array_elements_text(p_value) with ordinality x(v, o);
      if (select count(distinct v) from unnest(v_ids) v) <> coalesce(array_length(v_ids, 1), 0) then
        perform private.erp_invalid('bad_value', p_field.id); end if;
      if coalesce(array_length(v_ids, 1), 0) > 50 then perform private.erp_invalid('too_many_people', p_field.id); end if;
      if coalesce(array_length(v_ids, 1), 0) = 0 then return null; end if;
      if not v_multi and array_length(v_ids, 1) > 1 then perform private.erp_invalid('person_single', p_field.id); end if;
    end if;
    foreach v_id in array v_ids loop
      begin v_p := v_id::uuid;
      exception when invalid_text_representation then perform private.erp_invalid('bad_person', p_field.id); end;
      if not (v_p::text = any(v_keep))
         and (not exists (select 1 from public.profiles pr where pr.id = v_p and pr.company_id = v_co and pr.active)
              or private.is_test_account(v_p)) then
        perform private.erp_invalid('bad_person', p_field.id); end if;
      v_ids := array_replace(v_ids, v_id, v_p::text);
    end loop;
    if (select count(distinct v) from unnest(v_ids) v) <> array_length(v_ids, 1) then
      perform private.erp_invalid('bad_value', p_field.id); end if;
    if v_multi then return to_jsonb(v_ids); end if;
    return to_jsonb(v_ids[1]);
  end if;
  perform private.erp_invalid('bad_value', p_field.id);
  return null;
end; $_$;

create or replace function private.erp_cell(p_field public.erp_fields, p_value jsonb) returns jsonb
  language sql stable security definer set search_path to '' as $$
  select private.erp_cell(p_field, p_value, null::jsonb);
$$;
revoke all on function private.erp_cell(public.erp_fields, jsonb, jsonb) from public, anon, authenticated;
revoke all on function private.erp_cell(public.erp_fields, jsonb) from public, anon, authenticated;

create or replace function private.erp_people_computed(p_table uuid, p_comp jsonb) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select coalesce(jsonb_object_agg(p.id::text, jsonb_build_object('id', p.id, 'full_name', p.full_name, 'active', p.active)), '{}'::jsonb)
    from public.profiles p
   where p.company_id = private.erp_company()
     and p.id::text in (
       select pv.v
         from jsonb_each(coalesce(p_comp, '{}'::jsonb)) r
         cross join lateral jsonb_each(r.value) fv
         cross join lateral jsonb_array_elements(case when jsonb_typeof(fv.value) = 'array' then fv.value else '[]'::jsonb end) it
         cross join lateral jsonb_array_elements_text(case jsonb_typeof(it -> 'v') when 'array' then it -> 'v'
                                                           when 'string' then jsonb_build_array(it -> 'v') else '[]'::jsonb end) pv(v)
        where fv.key in (select lk.id::text from public.erp_fields lk
                           join public.erp_fields tg on tg.id = (lk.config ->> 'target_field_id')::uuid
                          where lk.table_id = p_table and lk.type = 'lookup' and tg.type = 'person'));
$$;

create or replace function private.erp_people_of(p_table uuid, p_rows jsonb) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select coalesce(jsonb_object_agg(p.id::text, jsonb_build_object('id', p.id, 'full_name', p.full_name,
           'active', p.active)), '{}'::jsonb)
    from public.profiles p
   where p.company_id = private.erp_company()
     and p.id::text in (select pv.v
                          from jsonb_array_elements(p_rows) e
                          cross join (select id from public.erp_fields where table_id = p_table and type = 'person') f
                          cross join lateral jsonb_array_elements_text(case jsonb_typeof(e->'cells'->(f.id::text))
                                 when 'array' then e->'cells'->(f.id::text)
                                 when 'string' then jsonb_build_array(e->'cells'->(f.id::text)) else '[]'::jsonb end) pv(v));
$$;

create or replace function private.erp_prefs_clean(p_table uuid, p_prefs jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_out jsonb := p_prefs;
begin
  if jsonb_typeof(p_prefs) is distinct from 'object' then return p_prefs; end if;
  if jsonb_typeof(p_prefs -> 'sort') = 'array' then
    v_out := jsonb_set(v_out, '{sort}', coalesce((select jsonb_agg(t.e order by t.o)
        from jsonb_array_elements(p_prefs -> 'sort') with ordinality t(e, o)
       where not exists (select 1 from public.erp_fields f
                          where f.table_id = p_table and f.type in ('link', 'lookup', 'rollup') and f.id::text = (t.e ->> 'field'))),
      '[]'::jsonb));
  end if;
  if jsonb_typeof(p_prefs #> '{filter,conds}') = 'array' then
    v_out := jsonb_set(v_out, '{filter,conds}', coalesce((select jsonb_agg(t.e order by t.o)
        from jsonb_array_elements(p_prefs #> '{filter,conds}') with ordinality t(e, o)
       where not exists (select 1 from public.erp_fields f
                          where f.table_id = p_table and f.type in ('lookup', 'rollup') and f.id::text = (t.e ->> 'field'))
         and not exists (select 1 from public.erp_fields f
                          where f.table_id = p_table and f.type = 'person' and f.id::text = (t.e ->> 'field')
                            and (t.e ->> 'op') = 'all_of' and coalesce(f.config ->> 'multiple', 'false') <> 'true')),
      '[]'::jsonb));
  end if;
  return v_out;
end; $$;

create or replace function private.erp_query_order(p_table uuid, p_sort jsonb) RETURNS text
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  s jsonb; v_f public.erp_fields; v_dir text; v_c text; v_k text; v_e text; v_ids text[]; v_arr text;
  v_parts text[] := '{}';
begin
  if p_sort is null then return ''; end if;
  if jsonb_typeof(p_sort) <> 'array' or jsonb_array_length(p_sort) > 3 then perform private.erp_invalid('bad_query'); end if;
  for s in select x from jsonb_array_elements(p_sort) x loop
    if jsonb_typeof(s) <> 'object' then perform private.erp_invalid('bad_query'); end if;
    v_f := private.erp_query_field(p_table, s->'field');
    if v_f.type = 'link' then perform private.erp_invalid('bad_query', v_f.id); end if;
    if jsonb_typeof(s->'dir') is distinct from 'string' or s->>'dir' not in ('asc', 'desc') then
      perform private.erp_invalid('bad_query'); end if;
    v_dir := s->>'dir';
    v_k := format('%L', v_f.id::text);
    v_c := format('(r.cells -> %s)', v_k);
    select coalesce(array_agg(o->>'id' order by ord), '{}') into v_ids
      from jsonb_array_elements(coalesce(v_f.config->'options', '[]'::jsonb)) with ordinality t(o, ord);
    v_arr := format('%L::text[]', v_ids::text);
    v_e := case v_f.type
      when 'text' then format('((r.cells ->> %s) collate "fa-IR-x-icu")', v_k)
      when 'long_text' then format('((r.cells ->> %s) collate "fa-IR-x-icu")', v_k)
      when 'number' then format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c)
      when 'money' then format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c)
      when 'auto_number' then 'r.auto_no'
      when 'date' then format('((r.cells ->> %s) collate "C")', v_k)
      when 'single_select' then format('array_position(%s, r.cells ->> %s)', v_arr, v_k)
      when 'multi_select' then format('array_position(%s, %s ->> 0)', v_arr, v_c)
      when 'checkbox' then format('(case when %s is not null then 0 else 1 end)', v_c)
      when 'person' then format('(select p.full_name collate "fa-IR-x-icu" from public.profiles p where p.id::text = (case jsonb_typeof(r.cells -> %s) when ''array'' then r.cells -> %s ->> 0 else r.cells ->> %s end))', v_k, v_k, v_k)
      when 'currency' then format('(select cu.position from public.erp_currencies cu where cu.company_id = %L and cu.id::text = (%s ->> ''c''))',
        v_f.company_id::text, v_c)
    end;
    if v_e is null then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_parts := v_parts || (v_e || ' ' || v_dir || ' nulls last');
  end loop;
  return array_to_string(v_parts, ', ');
end; $$;

create or replace function private.erp_query_search(p_table uuid, p_search text) RETURNS text
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_s text := lower(btrim(coalesce(p_search, ''))); f record; v_ids text[]; v_parts text[] := '{}';
begin
  if v_s = '' then return 'true'; end if;
  v_parts := v_parts || format('strpos(r.auto_no::text, %L) > 0', v_s);
  for f in select * from public.erp_fields x where x.table_id = p_table and x.active loop
    if f.type in ('text', 'long_text') then
      v_parts := v_parts || format('strpos(lower(r.cells ->> %L), %L) > 0', f.id::text, v_s);
    elsif f.type in ('single_select', 'multi_select') then
      select array_agg(o->>'id') into v_ids
        from jsonb_array_elements(coalesce(f.config->'options', '[]'::jsonb)) o
       where strpos(lower(coalesce(o->>'name_fa', '')), v_s) > 0 or strpos(lower(coalesce(o->>'name_en', '')), v_s) > 0;
      if v_ids is not null then
        v_parts := v_parts || format('(r.cells -> %L) ?| %L::text[]', f.id::text, v_ids::text);
      end if;
    elsif f.type = 'person' then
      v_parts := v_parts || format('exists (select 1 from jsonb_array_elements_text(case jsonb_typeof(r.cells -> %2$L) when ''array'' then r.cells -> %2$L when ''string'' then jsonb_build_array(r.cells -> %2$L) else ''[]''::jsonb end) pe(v) join public.profiles p on p.id::text = pe.v where p.company_id = %1$L and strpos(lower(p.full_name), %3$L) > 0)',
        f.company_id::text, f.id::text, v_s);
    end if;
  end loop;
  return '(' || array_to_string(v_parts, ' or ') || ')';
end; $$;

create or replace function private.erp_query_where(p_table uuid, p_filter jsonb) RETURNS text
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_mode text := 'and'; v_conds jsonb; cd jsonb; v_f public.erp_fields; v_op text; v_val jsonb; v_c text; v_ops text[];
  v_kind text; v_frag text; v_parts text[] := '{}'; v_txt text; v_arr text; v_d date; v_s text; v_cmp text;
  v_me uuid := auth.uid(); v_n int; v_lk uuid; v_kc text; v_oc text;
begin
  if p_filter is null then return 'true'; end if;
  if jsonb_typeof(p_filter) <> 'object' then perform private.erp_invalid('bad_query'); end if;
  if p_filter ? 'mode' then v_mode := p_filter->>'mode'; end if;
  if jsonb_typeof(p_filter->'mode') is distinct from 'string' and p_filter ? 'mode' then
    perform private.erp_invalid('bad_query'); end if;
  if v_mode not in ('and', 'or') then perform private.erp_invalid('bad_query'); end if;
  v_conds := coalesce(p_filter->'conds', '[]'::jsonb);
  if jsonb_typeof(v_conds) <> 'array' or jsonb_array_length(v_conds) > 20 then perform private.erp_invalid('bad_query'); end if;
  for cd in select x from jsonb_array_elements(v_conds) x loop
    if jsonb_typeof(cd) <> 'object' then perform private.erp_invalid('bad_query'); end if;
    v_f := private.erp_query_field(p_table, cd->'field');
    if jsonb_typeof(cd->'op') is distinct from 'string' then perform private.erp_invalid('bad_query'); end if;
    v_op := cd->>'op';
    v_val := cd->'value';
    if v_f.type = 'link' then
      -- link fields: empty / not_empty / any_of (1-100 row ids) over the live edges on this field's side
      if v_op not in ('empty', 'not_empty', 'any_of') then perform private.erp_invalid('bad_query', v_f.id); end if;
      if coalesce((v_f.config->>'owner')::boolean, false) then
        v_lk := v_f.id; v_kc := 'from_row'; v_oc := 'to_row';
      else
        v_lk := (v_f.config->>'reverse_field_id')::uuid; v_kc := 'to_row'; v_oc := 'from_row';
      end if;
      v_s := '';
      if v_op = 'any_of' then
        if jsonb_typeof(v_val) is distinct from 'array' then perform private.erp_invalid('bad_query', v_f.id); end if;
        v_n := jsonb_array_length(v_val);
        if v_n < 1 or v_n > 100
           or exists (select 1 from jsonb_array_elements(v_val) x where jsonb_typeof(x) <> 'string'
                        or (x #>> '{}') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') then
          perform private.erp_invalid('bad_query', v_f.id); end if;
        v_s := format(' and l.%s = any(%L::uuid[])', v_oc, (select array_agg(x #>> '{}')::text from jsonb_array_elements(v_val) x));
      end if;
      v_parts := v_parts || format('(%sexists (select 1 from public.erp_links l where l.field_id = %L and l.%s = r.id and l.deleted_at is null%s))',
        case when v_op = 'empty' then 'not ' else '' end, v_lk::text, v_kc, v_s);
      continue;
    end if;
    v_ops := case v_f.type
      when 'text' then array['contains','not_contains','is','is_not','empty','not_empty']
      when 'long_text' then array['contains','not_contains','is','is_not','empty','not_empty']
      when 'number' then array['eq','ne','lt','lte','gt','gte','empty','not_empty']
      when 'money' then array['eq','ne','lt','lte','gt','gte','empty','not_empty']
      when 'auto_number' then array['eq','ne','lt','lte','gt','gte']
      when 'date' then array['is','before','after','on_or_before','on_or_after','empty','not_empty']
      when 'single_select' then array['any_of','none_of','empty','not_empty']
      when 'multi_select' then array['any_of','all_of','none_of','empty','not_empty']
      when 'checkbox' then array['checked','not_checked']
      when 'person' then case when coalesce(v_f.config->>'multiple', 'false') = 'true'
                              then array['any_of','all_of','none_of','me','empty','not_empty']
                              else array['any_of','none_of','me','empty','not_empty'] end
      when 'currency' then array['any_of','empty']
    end;
    if v_ops is null then perform private.erp_invalid('bad_query', v_f.id); end if;
    if not (v_op = any(v_ops)) then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_c := format('(r.cells -> %L)', v_f.id::text);
    if v_op in ('empty', 'not_empty', 'checked', 'not_checked', 'me') then
      v_kind := 'none';
    elsif v_f.type in ('text', 'long_text') then v_kind := 'text';
    elsif v_f.type in ('number', 'money', 'auto_number') then v_kind := 'num';
    elsif v_f.type = 'date' then v_kind := 'date';
    else v_kind := 'list'; end if;

    if v_kind = 'text' then
      if jsonb_typeof(v_val) is distinct from 'string' or char_length(v_val #>> '{}') > 10000 then
        perform private.erp_invalid('bad_query', v_f.id); end if;
      v_s := v_val #>> '{}';
    elsif v_kind = 'num' then
      if jsonb_typeof(v_val) is distinct from 'number' then perform private.erp_invalid('bad_query', v_f.id); end if;
    elsif v_kind = 'date' then
      if jsonb_typeof(v_val) is distinct from 'string' or (v_val #>> '{}') !~ '^\d{4}-\d{2}-\d{2}$' then
        perform private.erp_invalid('bad_query', v_f.id); end if;
      begin v_d := (v_val #>> '{}')::date;
      exception when datetime_field_overflow or invalid_datetime_format then
        perform private.erp_invalid('bad_query', v_f.id); end;
      if to_char(v_d, 'YYYY-MM-DD') <> (v_val #>> '{}') then perform private.erp_invalid('bad_query', v_f.id); end if;
    elsif v_kind = 'list' then
      if jsonb_typeof(v_val) is distinct from 'array' then perform private.erp_invalid('bad_query', v_f.id); end if;
      v_n := jsonb_array_length(v_val);
      if v_n < 1 or v_n > 500
         or exists (select 1 from jsonb_array_elements(v_val) x where jsonb_typeof(x) <> 'string') then
        perform private.erp_invalid('bad_query', v_f.id); end if;
    end if;
    v_frag := null;
    if v_kind = 'none' then
      v_frag := case v_op
        when 'empty' then format('%s is null', v_c)
        when 'not_empty' then format('%s is not null', v_c)
        when 'checked' then format('%s is not null', v_c)
        when 'not_checked' then format('%s is null', v_c)
        when 'me' then format('(%s ? %L)', v_c, v_me::text)
      end;
    elsif v_kind = 'text' then
      v_txt := replace(replace(replace(v_s, chr(92), chr(92) || chr(92)), '%', chr(92) || '%'), '_', chr(92) || '_');
      v_frag := case v_op
        when 'contains' then format('((%s #>> ''{}'') ilike %L escape %L)', v_c, '%' || v_txt || '%', chr(92))
        when 'not_contains' then format('(%s is null or not ((%s #>> ''{}'') ilike %L escape %L))', v_c, v_c, '%' || v_txt || '%', chr(92))
        when 'is' then format('((%s #>> ''{}'') = %L)', v_c, v_s)
        when 'is_not' then format('(%s is null or (%s #>> ''{}'') <> %L)', v_c, v_c, v_s)
      end;
    elsif v_kind = 'num' then
      v_cmp := case v_op when 'eq' then '=' when 'ne' then '<>' when 'lt' then '<' when 'lte' then '<='
                         when 'gt' then '>' else '>=' end;
      v_frag := format('(%s %s %L::numeric)',
        case when v_f.type = 'auto_number' then 'r.auto_no'
             else format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c) end,
        v_cmp, v_val #>> '{}');
    elsif v_kind = 'date' then
      v_cmp := case v_op when 'is' then '=' when 'before' then '<' when 'after' then '>'
                         when 'on_or_before' then '<=' else '>=' end;
      v_frag := format('((%s #>> ''{}'') %s %L)', v_c, v_cmp, v_val #>> '{}');
    else
      v_arr := format('%L::text[]', (select array_agg(x #>> '{}')::text from jsonb_array_elements(v_val) x));
      if v_f.type = 'currency' then v_c := format('(%s -> ''c'')', v_c); end if;
      v_frag := case v_op
        when 'any_of' then format('(%s ?| %s)', v_c, v_arr)
        when 'all_of' then format('(%s ?& %s)', v_c, v_arr)
        when 'none_of' then format('(%s is null or not (%s ?| %s))', v_c, v_c, v_arr)
      end;
    end if;
    if v_frag is null then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_parts := v_parts || ('(' || v_frag || ')');
  end loop;
  if coalesce(array_length(v_parts, 1), 0) = 0 then return 'true'; end if;
  return '(' || array_to_string(v_parts, case v_mode when 'or' then ' or ' else ' and ' end) || ')';
end; $_$;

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
    elsif p_from in ('number', 'money', 'date') then
      v_out := p_cell #>> '{}';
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

  elsif p_to in ('money', 'number') and p_from in ('number', 'money') then
    return p_cell;
  end if;
  return 'null'::jsonb;
end; $_$;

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
            select array_agg(t.name_fa || ' › ' || f.name_fa order by t.name_fa collate "C", f.id)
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
        update public.erp_rows set cells = jsonb_set(cells, array[v_id::text], v_cellnew), version = version + 1,
          updated_at = now(), updated_by = auth.uid() where id = v_row.id;
        perform private.erp_log('row', v_row.id, v_table, v_row.id, v_id, 'update', v_row.version + 1,
          v_row.cell, v_cellnew, v_op);
      end loop;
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


-- who counts as assigned to a row: a person field of its table with "counts as assignment" that holds the person
create function private.erp_is_assigned(p_row uuid, p_uid uuid) returns boolean
  language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.erp_rows r
      join public.erp_fields f on f.table_id = r.table_id and f.type = 'person' and f.active
                              and coalesce(f.config ->> 'assign', 'false') = 'true'
     where r.id = p_row and r.deleted_at is null and p_uid is not null
       and (r.cells -> f.id::text) ? p_uid::text);
$$;
revoke all on function private.erp_is_assigned(uuid, uuid) from public, anon, authenticated;
