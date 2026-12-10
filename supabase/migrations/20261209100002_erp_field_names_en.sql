-- ERP: English names required, Farsi optional for fields, tables, forms and modules (owner, 2026-12-09).
-- name_en becomes NOT NULL (filled from name_fa where missing), name_fa becomes nullable. Readers that put a
-- name into a sentence use coalesce(name_fa, name_en); name clash keys ignore an absent Farsi name.

update public.erp_fields  set name_en = name_fa where name_en is null;
update public.erp_tables  set name_en = name_fa where name_en is null;
update public.erp_forms   set name_en = name_fa where name_en is null;
update public.erp_modules set name_en = name_fa where name_en is null;

alter table public.erp_fields  alter column name_en set not null, alter column name_fa drop not null;
alter table public.erp_tables  alter column name_en set not null, alter column name_fa drop not null;
alter table public.erp_forms   alter column name_en set not null, alter column name_fa drop not null;
alter table public.erp_modules alter column name_en set not null, alter column name_fa drop not null;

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
  v_names text[]; v_ast jsonb; v_chk jsonb; v_tk text;
begin
  if p_type = 'formula' then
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
                        'checkbox','person','auto_number','formula','email','url','phone','percent','duration','rating',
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
                             'checkbox','person','auto_number','email','url','phone','percent','duration','rating',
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
            or (f.type = 'formula' and jsonb_typeof(f.config->'reads') = 'array' and f.config->'reads' ?| ids.a)))
  select array_agg(h.nm order by h.nm collate "C", h.id) from hits h;
$$;

create or replace function private.erp_formula_check(p_table uuid, p_self uuid, p_ast jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_sh int[]; v_k jsonb; v_reads uuid[]; v_cyc uuid[]; v_below int; v_above int; v_co uuid;
  v_deps uuid[]; v_dep uuid;
begin
  v_sh := private.erp_formula_shape(p_ast, p_self, 1);
  if v_sh[1] > 100 then perform private.erp_invalid('bad_formula', p_self, null, array['too_long', 'nodes']); end if;
  if v_sh[2] > 20 then perform private.erp_invalid('bad_formula', p_self, null, array['too_long', 'depth']); end if;
  v_k := private.erp_formula_kind(p_table, p_self, p_ast);
  select coalesce(array_agg(s.x order by s.o), '{}'::uuid[]) into v_reads
    from (select t.x, min(t.o) as o from unnest(private.erp_formula_reads(p_ast)) with ordinality t(x, o) group by t.x) s;
  select t.company_id into v_co from public.erp_tables t where t.id = p_table;

  -- a loop back to this field through any chain of formulas
  with recursive w(id, path) as (
    select r.x, array[r.x] from unnest(v_reads) as r(x)
    union all
    select y::uuid, w.path || y::uuid
      from w join public.erp_fields f on f.id = w.id and f.type = 'formula' and f.active and w.id <> p_self
      cross join lateral jsonb_array_elements_text(coalesce(f.config -> 'reads', '[]'::jsonb)) as y
     where y::uuid <> all (w.path) or y::uuid = p_self)
  select w.path into v_cyc from w where w.id = p_self limit 1;
  if v_cyc is not null then
    perform private.erp_invalid('bad_formula', p_self, null, array['cycle'] || coalesce(
      (select array_agg(n.name_fa order by n.o)
         from (select coalesce((select coalesce(f.name_fa, f.name_en) from public.erp_fields f where f.id = p_self), '') as name_fa, 0 as o
               union all
               select coalesce(f.name_fa, f.name_en), t.o from unnest(v_cyc) with ordinality t(x, o) join public.erp_fields f on f.id = t.x) n),
      '{}'::text[]));
  end if;

  -- chain length: this formula + the longest chain it reads + the longest chain of formulas that read it
  with recursive b(id, d) as (
    select r.x, 1 from unnest(v_reads) as r(x) join public.erp_fields f on f.id = r.x and f.type = 'formula' and f.active
    union all
    select g.id, b.d + 1
      from b join public.erp_fields f on f.id = b.id
      cross join lateral jsonb_array_elements_text(coalesce(f.config -> 'reads', '[]'::jsonb)) as y
      join public.erp_fields g on g.id = y::uuid and g.type = 'formula' and g.active
     where b.d < 10)
  select 1 + coalesce(max(b.d), 0) into v_below from b;
  with recursive u(id, d) as (
    select f.id, 1 from public.erp_fields f
     where f.company_id = v_co and f.type = 'formula' and f.active and f.id <> p_self
       and f.config -> 'reads' ? p_self::text
    union all
    select f.id, u.d + 1 from u join public.erp_fields f
      on f.company_id = v_co and f.type = 'formula' and f.active and f.id <> p_self and f.config -> 'reads' ? u.id::text
     where u.d < 10)
  select coalesce(max(u.d), 0), coalesce(array_agg(distinct u.id), '{}'::uuid[]) into v_above, v_deps from u;
  if v_below + v_above > 5 then
    perform private.erp_invalid('bad_formula', p_self, null, array['too_long', 'chain']); end if;

  -- every reference is inlined in full: this formula, expanded through the formulas it reads, stays within 1000 nodes ...
  if private.erp_formula_expanded(p_ast, null, null) > 1000 then
    perform private.erp_invalid('bad_formula', p_self, null, array['too_long', 'expanded']); end if;
  -- ... and so does every active formula that reads it (directly or through a chain), with this edit applied
  for v_dep in select d.x from unnest(v_deps) d(x) order by d.x loop
    if private.erp_formula_expanded((select g.config -> 'ast' from public.erp_fields g where g.id = v_dep), p_self, p_ast) > 1000 then
      perform private.erp_invalid('bad_formula', p_self, null,
        array['too_long', 'expanded', (select coalesce(g.name_fa, g.name_en) from public.erp_fields g where g.id = v_dep)]); end if;
  end loop;

  return jsonb_build_object('kind', v_k ->> 'k', 'reads', to_jsonb(v_reads))
    || case when v_k ->> 'k' = 'money' then jsonb_build_object('currency_field_id', v_k -> 'c') else '{}'::jsonb end;
end; $$;

create or replace function private.erp_formula_kind(p_table uuid, p_self uuid, p_node jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_f public.erp_fields; v_nm text; v_l jsonb; v_r jsonb; v_lk text; v_rk text; v_op text; v_fn text; e jsonb;
  v_ks text[] := '{}'; v_cs text[] := '{}'; v_args jsonb[] := '{}'; v_i int; v_j int; v_n numeric;
  function_list constant text[] := array['TODAY', 'DAYS', 'WORKDAYS', 'ROUND', 'ABS', 'MIN', 'MAX'];
begin
  if p_node ? 'n' then return jsonb_build_object('k', 'number', 'c', null);
  elsif p_node ? 'f' then
    select * into v_f from public.erp_fields f
     where f.id = (p_node ->> 'f')::uuid and f.table_id = p_table and f.active;
    if not found then
      select coalesce(f.name_fa, f.name_en) into v_nm from public.erp_fields f
       where f.id = (p_node ->> 'f')::uuid and f.company_id = private.erp_company();
      perform private.erp_invalid('bad_formula', p_self, null,
        array['unknown_field', coalesce(v_nm, ((p_node ->> 'f')::uuid)::text)]);
    end if;
    if v_f.type in ('number', 'auto_number', 'percent', 'duration', 'rating') then
      return jsonb_build_object('k', 'number', 'c', null);
    elsif v_f.type in ('created_at', 'updated_at') then return jsonb_build_object('k', 'date', 'c', null);
    elsif v_f.type = 'money' then return jsonb_build_object('k', 'money', 'c', v_f.config -> 'currency_field_id');
    elsif v_f.type = 'date' then return jsonb_build_object('k', 'date', 'c', null);
    elsif v_f.type = 'formula' then
      return jsonb_build_object('k', v_f.config -> 'kind', 'c', v_f.config -> 'currency_field_id');
    end if;
    perform private.erp_invalid('bad_formula', p_self, null, array['bad_kind', 'field', coalesce(v_f.name_fa, v_f.name_en), v_f.type]);
  elsif p_node ? 'neg' then
    v_l := private.erp_formula_kind(p_table, p_self, p_node -> 'neg');
    if v_l ->> 'k' = 'date' then
      perform private.erp_invalid('bad_formula', p_self, null, array['bad_kind', 'neg', 'date']); end if;
    return v_l;
  elsif p_node ? 'op' then
    v_op := p_node ->> 'op';
    v_l := private.erp_formula_kind(p_table, p_self, p_node -> 'a');
    v_r := private.erp_formula_kind(p_table, p_self, p_node -> 'b');
    v_lk := v_l ->> 'k'; v_rk := v_r ->> 'k';
    if v_op in ('+', '-') then
      if v_lk = 'number' and v_rk = 'number' then return v_l;
      elsif v_lk = 'money' and v_rk = 'money' then
        if v_l ->> 'c' is distinct from v_r ->> 'c' then
          perform private.erp_invalid('bad_formula', p_self, null, array['currency_mismatch',
            (select coalesce(f.name_fa, f.name_en) from public.erp_fields f where f.id = (v_l ->> 'c')::uuid),
            (select coalesce(f.name_fa, f.name_en) from public.erp_fields f where f.id = (v_r ->> 'c')::uuid)]);
        end if;
        return v_l;
      elsif v_lk = 'date' and v_rk = 'date' and v_op = '-' then return jsonb_build_object('k', 'number', 'c', null);
      elsif v_lk = 'date' and v_rk = 'number' then return v_l;
      end if;
    elsif v_op = '*' then
      if v_lk = 'number' and v_rk = 'number' then return v_l;
      elsif v_lk = 'money' and v_rk = 'number' then return v_l;
      elsif v_lk = 'number' and v_rk = 'money' then return v_r;
      end if;
    else
      if v_lk = 'number' and v_rk = 'number' then return v_l;
      elsif v_lk = 'money' and v_rk = 'number' then return v_l;
      end if;
    end if;
    perform private.erp_invalid('bad_formula', p_self, null, array['bad_kind', v_op, v_lk, v_rk]);
  end if;

  -- a call: its name first, then the arguments in order, then arity and kinds
  v_fn := p_node ->> 'fn';
  if not (v_fn = any (function_list)) then
    perform private.erp_invalid('bad_formula', p_self, null, array['unknown_function', v_fn]); end if;
  for e in select x from jsonb_array_elements(p_node -> 'args') x loop
    v_r := private.erp_formula_kind(p_table, p_self, e);
    v_ks := v_ks || (v_r ->> 'k'); v_cs := v_cs || coalesce(v_r ->> 'c', ''); v_args := v_args || e;
  end loop;
  v_i := coalesce(array_length(v_ks, 1), 0);
  if v_fn = 'TODAY' then
    if v_i = 0 then return jsonb_build_object('k', 'date', 'c', null); end if;
  elsif v_fn in ('DAYS', 'WORKDAYS') then
    if v_i = 1 and v_ks[1] = 'date' then return jsonb_build_object('k', 'number', 'c', null); end if;
  elsif v_fn = 'ROUND' then
    if v_i = 2 and v_ks[1] in ('number', 'money') and v_args[2] ? 'n' then
      v_n := (v_args[2] ->> 'n')::numeric;
      if v_n = trunc(v_n) and v_n between 0 and 4 then
        return jsonb_build_object('k', v_ks[1], 'c', nullif(v_cs[1], '')); end if;
    end if;
  elsif v_fn = 'ABS' then
    if v_i = 1 and v_ks[1] in ('number', 'money') then
      return jsonb_build_object('k', v_ks[1], 'c', nullif(v_cs[1], '')); end if;
  else
    if v_i between 2 and 10 then
      if v_ks = array_fill(v_ks[1], array[v_i]) and v_ks[1] in ('number', 'date') then
        return jsonb_build_object('k', v_ks[1], 'c', null);
      elsif v_ks = array_fill('money'::text, array[v_i]) then
        for v_j in 2 .. v_i loop
          if v_cs[v_j] <> v_cs[1] then
            perform private.erp_invalid('bad_formula', p_self, null, array['currency_mismatch',
              (select coalesce(f.name_fa, f.name_en) from public.erp_fields f where f.id = nullif(v_cs[1], '')::uuid),
              (select coalesce(f.name_fa, f.name_en) from public.erp_fields f where f.id = nullif(v_cs[v_j], '')::uuid)]);
          end if;
        end loop;
        return jsonb_build_object('k', 'money', 'c', nullif(v_cs[1], ''));
      end if;
    end if;
  end if;
  perform private.erp_invalid('bad_formula', p_self, null, array['bad_args', v_fn]);
  return null;
end; $$;

create or replace function private.erp_link_set(p_field public.erp_fields, p_row uuid, p_val jsonb, p_client_op uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_is_owner boolean; v_owner uuid; v_opp public.erp_fields; v_target uuid;
  v_cur uuid[]; v_new uuid[]; v_add uuid[]; v_rem uuid[]; v_x uuid; v_xver int; v_xtab uuid;
  v_old jsonb := '{}'::jsonb; v_xo uuid[]; v_xn uuid[]; v_in uuid[]; v_n int; v_h uuid;
begin
  if not p_field.active then perform private.erp_invalid('retired', p_field.id); end if;
  v_is_owner := coalesce((p_field.config->>'owner')::boolean, false);
  v_owner := case when v_is_owner then p_field.id else (p_field.config->>'reverse_field_id')::uuid end;
  select * into v_opp from public.erp_fields where id = (p_field.config->>'reverse_field_id')::uuid;
  v_target := (p_field.config->>'target_table_id')::uuid;
  v_cur := private.erp_link_side(p_field, p_row);
  -- parse
  if p_val is null or jsonb_typeof(p_val) = 'null' then v_new := '{}'::uuid[];
  elsif jsonb_typeof(p_val) = 'array' then v_new := private.erp_link_ids(p_val, p_field.id);
  elsif jsonb_typeof(p_val) = 'object' then
    if (select count(*) from jsonb_object_keys(p_val)) <> 2 or not (p_val ? 'added') or not (p_val ? 'removed') then
      perform private.erp_invalid('bad_value', p_field.id); end if;
    v_add := private.erp_link_ids(p_val->'added', p_field.id);
    v_rem := private.erp_link_ids(p_val->'removed', p_field.id);
    if exists (select 1 from unnest(v_add) a where a = any(v_rem)) then
      perform private.erp_invalid('bad_value', p_field.id); end if;
    v_new := array(select x from unnest(v_cur) with ordinality t(x, o) where x <> all(v_rem) order by o)
          || array(select x from unnest(v_add) with ordinality t(x, o) where x <> all(v_cur) order by o);
  else perform private.erp_invalid('bad_value', p_field.id); end if;
  v_add := array(select x from unnest(v_new) with ordinality t(x, o) where x <> all(v_cur) order by o);
  v_rem := array(select x from unnest(v_cur) with ordinality t(x, o) where x <> all(v_new) order by o);
  if v_new = v_cur then return null; end if;
  if v_is_owner is false and cardinality(v_add) = 0 and cardinality(v_rem) = 0 then return null; end if;
  -- targets exist and are live; target table / module not retired
  if cardinality(v_add) > 0 then
    select count(*) into v_n from public.erp_rows r
     where r.id = any(v_add) and r.table_id = v_target and r.company_id = v_co and r.deleted_at is null;
    if v_n <> cardinality(v_add) then perform private.erp_invalid('bad_value', p_field.id); end if;
    if exists (select 1 from public.erp_tables t where t.id = v_target
                 and (t.retired_at is not null
                      or exists (select 1 from public.erp_modules m where m.id = t.module_id and m.retired_at is not null))) then
      perform private.erp_invalid('retired'); end if;
  end if;
  perform 1 from (select id from public.erp_rows where id = any(array[p_row] || v_add || v_rem) order by id for update) l;
  -- single / cap on the final state
  if not coalesce((p_field.config->>'multiple')::boolean, false) and cardinality(v_new) > 1 then
    perform private.erp_invalid('link_single', p_field.id); end if;
  if v_is_owner and cardinality(v_new) > 1000 then perform private.erp_invalid('too_many_links', p_field.id); end if;
  foreach v_x in array v_add loop
    if not v_is_owner then
      if (select count(*) from public.erp_links l where l.field_id = v_owner and l.from_row = v_x and l.deleted_at is null) >= 1000 then
        perform private.erp_invalid('too_many_links', p_field.id); end if;
      if not coalesce((v_opp.config->>'multiple')::boolean, false) then
        v_h := null;
        select l.to_row into v_h from public.erp_links l
         where l.field_id = v_owner and l.from_row = v_x and l.deleted_at is null order by l.created_at limit 1;
        if v_h is not null then
          raise exception 'erp: invalid input' using errcode = '22023', detail = jsonb_strip_nulls(jsonb_build_object(
            'reason', 'link_single', 'field_id', p_field.id, 'clash_field_id', v_opp.id,
            'clash_name_fa', coalesce(v_opp.name_fa, v_opp.name_en), 'clash_name_en', v_opp.name_en,
            'names', jsonb_build_array(private.erp_row_title(v_x), private.erp_row_title(v_h))))::text;
        end if;
      end if;
    else
      if not coalesce((v_opp.config->>'multiple')::boolean, false) then
        v_h := null;
        select l.from_row into v_h from public.erp_links l
         where l.field_id = v_owner and l.to_row = v_x and l.from_row <> p_row and l.deleted_at is null
         order by l.created_at limit 1;
        if v_h is not null then
          raise exception 'erp: invalid input' using errcode = '22023', detail = jsonb_strip_nulls(jsonb_build_object(
            'reason', 'link_single', 'field_id', p_field.id, 'clash_field_id', v_opp.id,
            'clash_name_fa', coalesce(v_opp.name_fa, v_opp.name_en), 'clash_name_en', v_opp.name_en,
            'names', jsonb_build_array(private.erp_row_title(v_x), private.erp_row_title(v_h))))::text;
        end if;
      end if;
    end if;
  end loop;
  -- owner lists of the other rows before the write (when they hold the owner side)
  if not v_is_owner then
    foreach v_x in array (v_add || v_rem) loop
      v_old := v_old || jsonb_build_object(v_x::text, to_jsonb(private.erp_link_side(v_opp, v_x)));
    end loop;
  end if;
  -- write edges
  foreach v_x in array v_rem loop
    update public.erp_links set deleted_at = now(), deleted_by = auth.uid()
     where field_id = v_owner and deleted_at is null
       and ((v_is_owner and from_row = p_row and to_row = v_x) or (not v_is_owner and from_row = v_x and to_row = p_row));
  end loop;
  if v_is_owner then
    update public.erp_links l set position = t.o - 1
      from unnest(v_new) with ordinality t(x, o)
     where l.field_id = v_owner and l.from_row = p_row and l.to_row = t.x and l.deleted_at is null and l.position <> t.o - 1;
    insert into public.erp_links(company_id, field_id, from_row, to_row, position, created_by)
      select v_co, v_owner, p_row, t.x, t.o - 1, auth.uid()
        from unnest(v_new) with ordinality t(x, o) where t.x = any(v_add);
  else
    foreach v_x in array v_add loop
      insert into public.erp_links(company_id, field_id, from_row, to_row, position, created_by)
        values (v_co, v_owner, v_x, p_row, coalesce((select max(l.position) from public.erp_links l
          where l.field_id = v_owner and l.from_row = v_x and l.deleted_at is null), -1) + 1, auth.uid());
    end loop;
  end if;
  -- bump and log the rows on the other side
  foreach v_x in array (v_add || v_rem) loop
    update public.erp_rows set version = version + 1, updated_at = now(), updated_by = auth.uid()
     where id = v_x returning version, table_id into v_xver, v_xtab;
    if not v_is_owner then
      v_xo := array(select jsonb_array_elements_text(v_old -> v_x::text)::uuid);
      v_xn := private.erp_link_side(v_opp, v_x);
      perform private.erp_log('row', v_x, v_xtab, v_x, v_opp.id, 'update', v_xver,
        case when cardinality(v_xo) = 0 then null else to_jsonb(v_xo) end,
        case when cardinality(v_xn) = 0 then null else to_jsonb(v_xn) end, p_client_op);
    else
      perform private.erp_log('row', v_x, v_xtab, v_x, v_opp.id, 'update', v_xver, null,
        jsonb_build_object('added', case when v_x = any(v_add) then jsonb_build_array(p_row) else '[]'::jsonb end,
                           'removed', case when v_x = any(v_rem) then jsonb_build_array(p_row) else '[]'::jsonb end), p_client_op);
    end if;
  end loop;
  if v_is_owner then
    return jsonb_build_object('f', p_field.id, 'o', case when cardinality(v_cur) = 0 then null else to_jsonb(v_cur) end,
      'n', case when cardinality(v_new) = 0 then null else to_jsonb(v_new) end);
  end if;
  return jsonb_build_object('f', p_field.id, 'o', null,
    'n', jsonb_build_object('added', to_jsonb(v_add), 'removed', to_jsonb(v_rem)));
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

create or replace function public.app_erp_retire_form(p_id uuid, p_active boolean) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_co uuid := private.erp_company(); v_f public.erp_forms; v_oldj jsonb; v_ver int;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if p_active is null then perform private.erp_invalid('bad_value'); end if;
  select * into v_f from public.erp_forms where id = p_id for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_f.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  perform 1 from public.erp_tables where id = v_f.table_id for update;
  if v_f.active = p_active then return; end if;
  if p_active and exists (select 1 from public.erp_forms o
       where o.table_id = v_f.table_id and o.active and o.id <> p_id
         and (private.erp_name_key(o.name_fa) = any(array_remove(array[private.erp_name_key(v_f.name_fa), private.erp_name_key(v_f.name_en)], ''))
              or private.erp_name_key(o.name_en) = any(array_remove(array[private.erp_name_key(v_f.name_fa), private.erp_name_key(v_f.name_en)], ''))))
  then perform private.erp_invalid('name_taken'); end if;
  v_oldj := private.erp_form_json(p_id);
  update public.erp_forms set active = p_active, version = version + 1, updated_at = now(), updated_by = auth.uid()
   where id = p_id returning version into v_ver;
  perform private.erp_log('form', p_id, v_f.table_id, null, null, case when p_active then 'restore' else 'retire' end,
    v_ver, v_oldj, private.erp_form_json(p_id), null);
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
          'email','url','phone','percent','duration','rating') then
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

create or replace function public.app_erp_save_form(p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_id uuid; v_old public.erp_forms; v_exists boolean;
  v_tid uuid; v_tbl public.erp_tables; v_fa text; v_en text; v_ifa text; v_ien text; v_kind text; v_items jsonb;
  v_pos int; v_ver int; v_oldj jsonb; v_new jsonb; v_content boolean;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
    -- lock order: the form row, then its table row
    select * into v_old from public.erp_forms where id = v_id for update;
    v_exists := found;
    if v_exists and v_old.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
    if v_exists then
      if p ? 'table_id' and nullif(p->>'table_id', '')::uuid is distinct from v_old.table_id then
        perform private.erp_invalid('bad_value'); end if;
      v_tid := v_old.table_id;
    else
      v_tid := nullif(p->>'table_id', '')::uuid;
    end if;
    select * into v_tbl from public.erp_tables where id = v_tid and company_id = v_co for update;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if v_tbl.retired_at is not null
       or exists (select 1 from public.erp_modules m where m.id = v_tbl.module_id and m.retired_at is not null) then
      perform private.erp_invalid('retired'); end if;
    v_kind := case when p ? 'kind' then p->>'kind' else v_old.kind end;
    if v_kind is null or v_kind not in ('create', 'update') then perform private.erp_invalid('bad_value'); end if;
    v_fa := case when p ? 'name_fa' then nullif(btrim(coalesce(p->>'name_fa', '')), '') else v_old.name_fa end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    v_ifa := case when p ? 'intro_fa' then nullif(btrim(coalesce(p->>'intro_fa', '')), '') else v_old.intro_fa end;
    v_ien := case when p ? 'intro_en' then nullif(btrim(coalesce(p->>'intro_en', '')), '') else v_old.intro_en end;
    if v_en is null then perform private.erp_invalid('name_required'); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80
       or char_length(coalesce(v_ifa, '')) > 2000 or char_length(coalesce(v_ien, '')) > 2000 then
      perform private.erp_invalid('too_long'); end if;
    if not v_exists or v_old.active then
      if exists (select 1 from public.erp_forms o
                  where o.table_id = v_tid and o.active and o.id <> v_id
                    and (private.erp_name_key(o.name_fa) = any(array_remove(array[private.erp_name_key(v_fa), private.erp_name_key(v_en)], ''))
                         or private.erp_name_key(o.name_en) = any(array_remove(array[private.erp_name_key(v_fa), private.erp_name_key(v_en)], '')))) then
        perform private.erp_invalid('name_taken'); end if;
    end if;
    v_items := case when p ? 'items' then private.erp_form_items(v_tid, p->'items')
                    when v_exists then v_old.items else '[]'::jsonb end;
    if v_exists then
      v_pos := case when nullif(p->>'position', '') is not null then (p->>'position')::int else v_old.position end;
      v_content := (v_kind, v_fa, v_en, v_ifa, v_ien, v_items)
        is distinct from (v_old.kind, v_old.name_fa, v_old.name_en, v_old.intro_fa, v_old.intro_en, v_old.items);
      v_oldj := private.erp_form_json(v_id);
      if not v_content and v_pos = v_old.position then
        perform private.erp_op_put(v_op, 'save_form', v_oldj);
        return v_oldj;
      end if;
      v_ver := v_old.version + case when v_content then 1 else 0 end;
      update public.erp_forms set kind = v_kind, name_fa = v_fa, name_en = v_en, intro_fa = v_ifa, intro_en = v_ien,
        items = v_items, position = v_pos, version = v_ver, updated_at = now(), updated_by = auth.uid()
       where id = v_id;
    else
      if (select count(*) from public.erp_forms where table_id = v_tid) >= 50 then
        perform private.erp_invalid('too_many_forms'); end if;
      v_pos := (select coalesce(max(position), -1) + 1 from public.erp_forms where table_id = v_tid);
      v_ver := 1;
      insert into public.erp_forms(id, company_id, table_id, kind, name_fa, name_en, intro_fa, intro_en, items,
          version, position, created_by, updated_by)
        values (v_id, v_co, v_tid, v_kind, v_fa, v_en, v_ifa, v_ien, v_items, 1, v_pos, auth.uid(), auth.uid());
    end if;
    v_new := private.erp_form_json(v_id);
    perform private.erp_log('form', v_id, v_tid, null, null, case when v_exists then 'update' else 'create' end,
      v_ver, v_oldj, v_new, v_op);
    perform private.erp_op_put(v_op, 'save_form', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

create or replace function public.app_erp_save_module(p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_id uuid; v_old public.erp_modules; v_exists boolean;
  v_fa text; v_en text; v_pos int; v_oldj jsonb; v_new jsonb;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
    select * into v_old from public.erp_modules where id = v_id for update;
    v_exists := found;
    if v_exists and v_old.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_fa := case when p ? 'name_fa' then nullif(btrim(coalesce(p->>'name_fa', '')), '') else v_old.name_fa end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    if v_en is null then perform private.erp_invalid('name_required'); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80 then perform private.erp_invalid('too_long'); end if;
    v_pos := case when nullif(p->>'position', '') is not null then (p->>'position')::int
                  when v_exists then v_old.position
                  else (select coalesce(max(position), -1) + 1 from public.erp_modules where company_id = v_co) end;
    if v_exists then
      v_oldj := private.erp_module_json(v_id);
      update public.erp_modules set name_fa = v_fa, name_en = v_en, position = v_pos, updated_at = now(),
        updated_by = auth.uid() where id = v_id;
    else
      insert into public.erp_modules(id, company_id, name_fa, name_en, position, created_by, updated_by)
        values (v_id, v_co, v_fa, v_en, v_pos, auth.uid(), auth.uid());
    end if;
    v_new := private.erp_module_json(v_id);
    if v_new is distinct from v_oldj then
      perform private.erp_log('module', v_id, null, null, null, case when v_exists then 'update' else 'create' end,
        null, v_oldj, v_new, v_op);
    end if;
    perform private.erp_op_put(v_op, 'save_module', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

create or replace function public.app_erp_save_table(p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_id uuid; v_old public.erp_tables; v_exists boolean;
  v_mid uuid; v_mod public.erp_modules; v_fa text; v_en text; v_pos int; v_oldj jsonb; v_new jsonb; v_fid uuid;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
    select * into v_old from public.erp_tables where id = v_id;
    v_exists := found;
    if v_exists and v_old.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_mid := coalesce(nullif(p->>'module_id', '')::uuid, v_old.module_id);
    select * into v_mod from public.erp_modules where id = v_mid and company_id = v_co for share;
    if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
    if v_mod.retired_at is not null and (not v_exists or v_old.module_id <> v_mid) then
      perform private.erp_invalid('retired'); end if;
    if v_exists then
      select * into v_old from public.erp_tables where id = v_id for update;
    end if;
    v_fa := case when p ? 'name_fa' then nullif(btrim(coalesce(p->>'name_fa', '')), '') else v_old.name_fa end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    if v_en is null then perform private.erp_invalid('name_required'); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80 then perform private.erp_invalid('too_long'); end if;
    v_pos := case when nullif(p->>'position', '') is not null then (p->>'position')::int
                  when v_exists then v_old.position
                  else (select coalesce(max(position), -1) + 1 from public.erp_tables where module_id = v_mid) end;
    if v_exists then
      v_oldj := private.erp_table_json(v_id);
      update public.erp_tables set module_id = v_mid, name_fa = v_fa, name_en = v_en, position = v_pos,
        updated_at = now(), updated_by = auth.uid() where id = v_id;
      v_new := private.erp_table_json(v_id);
      if v_new is distinct from v_oldj then
        perform private.erp_log('table', v_id, v_id, null, null, 'update', null, v_oldj, v_new, v_op);
      end if;
    else
      insert into public.erp_tables(id, company_id, module_id, name_fa, name_en, position, created_by, updated_by)
        values (v_id, v_co, v_mid, v_fa, v_en, v_pos, auth.uid(), auth.uid());
      v_fid := gen_random_uuid();
      insert into public.erp_fields(id, company_id, table_id, type, name_fa, name_en, config, position, created_by, updated_by)
        values (v_fid, v_co, v_id, 'text', 'نام', 'Name', '{}', 0, auth.uid(), auth.uid());
      update public.erp_tables set primary_field_id = v_fid where id = v_id;
      v_new := private.erp_table_json(v_id);
      perform private.erp_log('table', v_id, v_id, null, null, 'create', null, null, v_new, v_op);
      perform private.erp_log('field', v_fid, v_id, null, v_fid, 'create', 1, null, private.erp_field_json(v_fid), v_op);
      perform private.erp_auto_columns(v_id);
    end if;
    perform private.erp_op_put(v_op, 'save_table', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $$;

