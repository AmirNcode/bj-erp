create or replace function private.erp_computed(p_table uuid, p_rows uuid[]) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_co uuid := private.erp_company(); v_out jsonb := '{}'::jsonb; v_part jsonb;
  f public.erp_fields; v_lf public.erp_fields; v_tf public.erp_fields; v_pf public.erp_fields;
  v_tt uuid; v_efield uuid; v_key text; v_oth text; v_ord text; v_owner boolean;
  v_from1 text; v_from2 text; v_lat text; v_rx text; v_cx text; v_cw text; v_val text; v_item text; v_agg text; v_dec int;
  v_fn text; v_cf text; v_show boolean; v_nv text; v_sql text;
  v_ex text; v_tk text; v_fk text; v_sx text; v_gate text; v_rtpl text; v_shape text;
begin
  if v_co is null or coalesce(array_length(p_rows, 1), 0) = 0 then return '{}'::jsonb; end if;
  -- Rial value of a money amount: %1$s row alias, %2$s the amount, %3$s its guard, %4$L currency field id, %5$L company
  v_rtpl := $r$(select round((%2$s) * coalesce(case when jsonb_typeof((%1$s.cells -> %4$L::text) -> 'r') = 'number'
                    then ((%1$s.cells -> %4$L::text) ->> 'r')::numeric end, cu.general_rate))
                  from public.erp_currencies cu
                 where cu.company_id = %5$L and cu.id::text = ((%1$s.cells -> %4$L::text) ->> 'c')
                   and (%3$s) and jsonb_typeof(%1$s.cells -> %4$L::text) = 'object'
                   and jsonb_typeof((%1$s.cells -> %4$L::text) -> 'c') = 'string')$r$;
  for f in select x.* from public.erp_fields x
            where x.table_id = p_table and x.company_id = v_co and x.active and x.type in ('link', 'lookup', 'rollup', 'formula')
            order by x.position, x.id loop
    v_part := null;
    if f.type = 'formula' then
      -- a formula over its own row: the finished value, key absent when empty (or when its text is over the size limit)
      begin
        v_ex := private.erp_formula_sql(f.id, 'r');
      exception when sqlstate '22023' then continue;
      end;
      v_fk := f.config->>'kind';
      if v_fk = 'date' then
        v_shape := 'to_jsonb(to_char(y.v, ''YYYY-MM-DD''))';
      elsif v_fk = 'money' then
        v_cf := f.config->>'currency_field_id';
        v_shape := 'jsonb_build_object(''v'', trim_scale(y.v), ''c'', coalesce(y.cells #> array[' || quote_literal(v_cf) || ', ''c''], ''null''::jsonb))'
          || ' || case when m.rial is null then ''{}''::jsonb else jsonb_build_object(''rial'', m.rial::text) end';
      else
        v_shape := 'to_jsonb(trim_scale(y.v))';
      end if;
      v_sql := format($f$
        select jsonb_object_agg(x.k::text, x.val)
          from (select y.k, %1$s as val
                  from (select r.id as k, r.cells, fq.fv as v
                          from public.erp_rows r cross join lateral (select %2$s as fv) fq
                         where r.id = any($1) and r.company_id = %3$L and r.table_id = %4$L and r.deleted_at is null) y
                  cross join lateral (select %5$s as rial) m
                 where y.v is not null) x$f$,
        v_shape, v_ex, v_co::text, p_table::text,
        case when v_fk = 'money' and coalesce((f.config->>'show_rial')::boolean, false)
             then format(v_rtpl, 'y', 'y.v', 'true', v_cf, v_co::text) else 'null::numeric' end);
      execute v_sql into v_part using p_rows;
      if v_part is not null then
        select v_out || coalesce(jsonb_object_agg(e.key, coalesce(v_out -> e.key, '{}'::jsonb) || jsonb_build_object(f.id::text, e.value)), '{}'::jsonb)
          into v_out from jsonb_each(v_part) e;
      end if;
      continue;
    end if;
    if f.type = 'link' then v_lf := f;
    else
      select * into v_lf from public.erp_fields l where l.id = (f.config->>'link_field_id')::uuid and l.active;
      if not found then continue; end if;
    end if;
    v_tt := (v_lf.config->>'target_table_id')::uuid;
    v_owner := coalesce((v_lf.config->>'owner')::boolean, false);
    if v_owner then
      v_efield := v_lf.id; v_key := 'l.from_row'; v_oth := 'l.to_row'; v_ord := 'l.position, l.created_at, l.to_row';
    else
      v_efield := (v_lf.config->>'reverse_field_id')::uuid; v_key := 'l.to_row'; v_oth := 'l.from_row';
      v_ord := 'l.created_at, l.from_row';
    end if;
    v_from1 := format('from public.erp_links l join public.erp_rows r on r.id = %s and r.deleted_at is null and r.company_id = %L',
      v_oth, v_co::text);
    v_from2 := format(' where l.field_id = %L and l.deleted_at is null and %s = any($1)', v_efield::text, v_key);
    v_lat := ''; v_cw := '';

    if f.type = 'link' then
      select p.* into v_pf from public.erp_fields p join public.erp_tables t on t.primary_field_id = p.id where t.id = v_tt;
      v_sql := format($f$
        select jsonb_object_agg(x.k::text, jsonb_build_object('rows', x.rws, 'total', x.tot))
          from (select e.k, max(e.tot) as tot, jsonb_agg(e.ref order by e.rn) as rws
                  from (select %1$s as k, count(*) over (partition by %1$s) as tot,
                               row_number() over (partition by %1$s order by %2$s) as rn,
                               jsonb_build_object('id', r.id, 'p', coalesce(r.cells -> %3$L::text, 'null'::jsonb)) %4$s as ref
                          %5$s%6$s) e
                 where e.rn <= %7$s group by e.k) x$f$,
        v_key, v_ord, v_pf.id::text,
        case when v_pf.type = 'auto_number' then '|| jsonb_build_object(''auto_no'', r.auto_no)' else '' end,
        v_from1, v_from2, case when v_owner then 1000 else 50 end);

    else
      v_fn := case when f.type = 'rollup' then f.config->>'fn' else 'lookup' end;
      v_tf := null;
      if f.config ? 'target_field_id' and jsonb_typeof(f.config->'target_field_id') = 'string' then
        select * into v_tf from public.erp_fields t where t.id = (f.config->>'target_field_id')::uuid and t.table_id = v_tt and t.active;
        if not found then continue; end if;
      end if;
      -- Rial value of a money field of the linked row (alias r); null when it has none
      v_rx := 'null::numeric'; v_tk := v_tf.type; v_ex := null;
      if v_tf.id is not null and v_tf.type = 'formula' then
        -- a formula target: its finished value per linked row comes from fq.fv (computed once per row)
        v_tk := v_tf.config->>'kind';
        begin
          v_ex := private.erp_formula_sql(v_tf.id, 'r');
        exception when sqlstate '22023' then continue;
        end;
        -- the kind must fit the function, else no value (instead of SQL that fails every read)
        if (v_fn = 'sum' and v_tk not in ('number', 'money')) or (v_fn = 'avg' and v_tk <> 'number')
           or (v_fn in ('min', 'max') and v_tk not in ('number', 'date')) then continue; end if;
        v_lat := format(' cross join lateral (select %s as fv) fq', v_ex);
        if v_tk = 'money' then
          v_cf := v_tf.config->>'currency_field_id';
          v_show := coalesce((v_tf.config->>'show_rial')::boolean, false);
          if v_show then v_rx := format(v_rtpl, 'r', 'fq.fv', 'fq.fv is not null', v_cf, v_co::text); end if;
          v_lat := v_lat || format(' cross join lateral (select %s as rial) m', v_rx);
        end if;
      elsif v_tf.id is not null and v_tf.type = 'money' then
        v_cf := v_tf.config->>'currency_field_id';
        v_show := coalesce((v_tf.config->>'show_rial')::boolean, false);
        if v_show then
          v_rx := format($r$(select round((r.cells ->> %1$L::text)::numeric * coalesce(case when jsonb_typeof((r.cells -> %2$L::text) -> 'r') = 'number'
                    then ((r.cells -> %2$L::text) ->> 'r')::numeric end, cu.general_rate))
                    from public.erp_currencies cu
                   where cu.company_id = %3$L and cu.id::text = ((r.cells -> %2$L::text) ->> 'c')
                     and jsonb_typeof(r.cells -> %1$L::text) = 'number' and jsonb_typeof(r.cells -> %2$L::text) = 'object'
                     and jsonb_typeof((r.cells -> %2$L::text) -> 'c') = 'string')$r$, v_tf.id::text, v_cf, v_co::text);
        end if;
        v_lat := format(' cross join lateral (select %s as rial) m', v_rx);
      end if;
      if f.type = 'rollup' and f.config ? 'condition' and jsonb_typeof(f.config->'condition') = 'object' then
        v_cw := ' and ' || private.erp_query_where(v_tt, f.config->'condition');
      end if;

      if f.type = 'lookup' then
        if v_tf.id is null then continue; end if;
        if v_tf.type = 'formula' then
          v_val := case when v_tk = 'date' then 'to_jsonb(to_char(fq.fv, ''YYYY-MM-DD''))' else 'to_jsonb(trim_scale(fq.fv))' end;
          v_cw := ' and fq.fv is not null';
        elsif v_tf.type = 'auto_number' then
          v_val := 'to_jsonb(r.auto_no)'; v_cw := ' and r.auto_no is not null';
        elsif v_tf.type in ('created_at', 'created_by', 'updated_at', 'updated_by') then
          v_val := format('to_jsonb(r.%I)', v_tf.type); v_cw := format(' and r.%I is not null', v_tf.type);
        else
          v_val := format('(r.cells -> %L::text)', v_tf.id::text); v_cw := format(' and (r.cells -> %L::text) is not null', v_tf.id::text);
        end if;
        v_item := format('jsonb_build_object(''row'', r.id, ''v'', %s)', v_val);
        if v_tk = 'money' then
          v_item := v_item || format(' || jsonb_build_object(''c'', coalesce(r.cells #> array[%L::text, ''c''], ''null''::jsonb))', v_cf)
            || ' || case when m.rial is null then ''{}''::jsonb else jsonb_build_object(''rial'', m.rial::text) end';
        end if;
        v_sql := format($f$
          select jsonb_object_agg(x.k::text, x.items)
            from (select %1$s as k, jsonb_agg(%2$s order by %3$s) as items %4$s%5$s%6$s group by %1$s) x$f$,
          v_key, v_item, v_ord, v_from1 || v_lat, v_from2, v_cw);

      else  -- rollup
        v_dec := coalesce((f.config->>'decimals')::int, 0);
        if v_fn in ('count', 'count_filled') then
          v_agg := case when v_fn = 'count' or v_tf.type = 'auto_number' then 'to_jsonb(count(*))'
                        when v_tf.type = 'formula' then 'to_jsonb(count(*) filter (where fq.fv is not null))'
                        when v_tf.type in ('created_at', 'created_by', 'updated_at', 'updated_by') then format('to_jsonb(count(*) filter (where r.%I is not null))', v_tf.type)
                        else format('to_jsonb(count(*) filter (where (r.cells -> %L::text) is not null))', v_tf.id::text) end;
          v_sql := format($f$
            select jsonb_object_agg(u.k::text, coalesce(x.val, to_jsonb(0)))
              from unnest($1) as u(k)
              left join (select %1$s as k, %2$s as val %3$s%4$s%5$s group by %1$s) x on x.k = u.k$f$,
            v_key, v_agg, v_from1 || case when v_tf.type = 'formula' then v_lat else '' end, v_from2, v_cw);
        elsif v_fn = 'sum' and v_tk = 'money' then
          v_sx := case when v_tf.type = 'formula' then 'fq.fv' else format('(r.cells ->> %L::text)::numeric', v_tf.id::text) end;
          v_gate := case when v_tf.type = 'formula' then 'fq.fv is not null'
                         else format('jsonb_typeof(r.cells -> %L::text) = ''number''', v_tf.id::text) end;
          v_sql := format($f$
            select jsonb_object_agg(z.k::text, jsonb_build_object('subtotals', z.subs, 'rial', z.rial, 'missing_rate', z.miss))
              from (select g.k,
                           jsonb_agg(jsonb_build_object('c', to_jsonb(g.c), 'amount', to_jsonb(trim_scale(g.s)))
                                     order by (g.c is null), cu.position, g.c) as subs,
                           case when %5$s and sum(g.n) = sum(g.nr) then to_jsonb(sum(g.rs)::text) else 'null'::jsonb end as rial,
                           (%5$s and sum(g.n) <> sum(g.nr)) as miss
                      from (select %1$s as k, (r.cells #>> array[%2$L::text, 'c']) as c,
                                   sum(%8$s) as s, count(*) as n, count(m.rial) as nr, sum(m.rial) as rs
                              %4$s and %9$s%6$s group by 1, 2) g
                      left join public.erp_currencies cu on cu.company_id = %7$L and cu.id::text = g.c
                     group by g.k) z$f$,
            v_key, v_cf, v_tf.id::text, v_from1 || v_lat || v_from2, v_show::text, v_cw, v_co::text, v_sx, v_gate);
        else
          v_nv := case when v_tf.type = 'formula' then 'fq.fv'
            else format('(case when jsonb_typeof(r.cells -> %1$L::text) = ''number'' then (r.cells ->> %1$L::text)::numeric end)', v_tf.id::text) end;
          v_agg := case
            when v_tf.type = 'formula' and v_tk = 'date' then format('to_jsonb(to_char(%s(fq.fv), ''YYYY-MM-DD''))', v_fn)
            when v_tf.type = 'auto_number' then format('to_jsonb(%s(r.auto_no))', v_fn)
            when v_tf.type in ('created_at', 'updated_at') then format('to_jsonb(%s(r.%I))', v_fn, v_tf.type)
            when v_tf.type = 'date' then format('to_jsonb(%s(case when jsonb_typeof(r.cells -> %L::text) = ''string'' then r.cells ->> %L::text end))',
              v_fn, v_tf.id::text, v_tf.id::text)
            when v_fn = 'avg' then format('to_jsonb(trim_scale(round(avg(%s), %s)))', v_nv,
              case when v_tf.type = 'percent' then v_dec + 2 else v_dec end)
            else format('to_jsonb(trim_scale(%s(%s)))', v_fn, v_nv) end;
          v_sql := format($f$
            select jsonb_object_agg(x.k::text, x.val)
              from (select %1$s as k, %2$s as val %3$s%4$s%5$s group by %1$s) x where x.val is not null$f$,
            v_key, v_agg, v_from1 || case when v_tf.type = 'formula' then v_lat else '' end, v_from2, v_cw);
        end if;
      end if;
    end if;

    execute v_sql into v_part using p_rows;
    if v_part is not null then
      select v_out || coalesce(jsonb_object_agg(e.key, coalesce(v_out -> e.key, '{}'::jsonb) || jsonb_build_object(f.id::text, e.value)), '{}'::jsonb)
        into v_out from jsonb_each(v_part) e;
    end if;
  end loop;
  return v_out;
end; $_$;

create or replace function private.erp_formula_expr(p_company uuid, p_node jsonb, p_alias text, p_depth integer, OUT o_sql text, OUT o_kind text) RETURNS record
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_f public.erp_fields; v_id text; v_a record; v_b record; v_op text; v_fn text; e jsonb; v_args text[] := '{}';
  v_kinds text[] := '{}'; v_r record; v_n int;
  c_today constant text := '(now() at time zone ''Asia/Tehran'')::date';
begin
  if p_node ? 'n' then
    if (p_node ->> 'n') !~ '^[0-9]+(\.[0-9]+)?$' then o_sql := 'null::numeric'; o_kind := 'number'; return; end if;
    o_sql := format('%L::numeric', p_node ->> 'n'); o_kind := 'number';
  elsif p_node ? 'f' then
    if lower(p_node ->> 'f') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      o_sql := 'null::numeric'; o_kind := 'number'; return; end if;
    v_id := ((p_node ->> 'f')::uuid)::text;
    select * into v_f from public.erp_fields f where f.id = v_id::uuid and f.company_id = p_company and f.active;
    if not found then o_sql := 'null::numeric'; o_kind := 'number'; return; end if;
    if v_f.type in ('number', 'money', 'percent', 'duration', 'rating') then
      o_sql := format('(case when jsonb_typeof(%s.cells -> %L) = ''number'' then (%s.cells ->> %L)::numeric end)',
        p_alias, v_id, p_alias, v_id);
      o_kind := case when v_f.type = 'money' then 'money' else 'number' end;
    elsif v_f.type in ('created_at', 'updated_at') then
      o_sql := format('((%s.%I at time zone interval ''+03:30'')::date)', p_alias, v_f.type);
      o_kind := 'date';
    elsif v_f.type = 'date' then
      o_sql := format('(case when jsonb_typeof(%s.cells -> %L) = ''string'' then (%s.cells ->> %L)::date end)',
        p_alias, v_id, p_alias, v_id);
      o_kind := 'date';
    elsif v_f.type = 'auto_number' then
      o_sql := format('(%s.auto_no)::numeric', p_alias); o_kind := 'number';
    elsif v_f.type = 'formula' then
      o_sql := '(' || private.erp_formula_sql(v_f.id, p_alias, p_depth + 1) || ')';
      o_kind := v_f.config ->> 'kind';
    else
      o_sql := 'null::numeric'; o_kind := 'number';
    end if;
  elsif p_node ? 'neg' then
    select * into v_a from private.erp_formula_expr(p_company, p_node -> 'neg', p_alias, p_depth);
    o_sql := format('(-(%s))', v_a.o_sql); o_kind := v_a.o_kind;
  elsif p_node ? 'op' then
    v_op := p_node ->> 'op';
    select * into v_a from private.erp_formula_expr(p_company, p_node -> 'a', p_alias, p_depth);
    select * into v_b from private.erp_formula_expr(p_company, p_node -> 'b', p_alias, p_depth);
    if v_op = '+' and v_a.o_kind = 'date' then
      o_sql := format('private.erp_date_add(%s, %s)', v_a.o_sql, v_b.o_sql); o_kind := 'date';
    elsif v_op = '-' and v_a.o_kind = 'date' and v_b.o_kind = 'date' then
      o_sql := format('((%s) - (%s))::numeric', v_a.o_sql, v_b.o_sql); o_kind := 'number';
    elsif v_op = '-' and v_a.o_kind = 'date' then
      o_sql := format('private.erp_date_add(%s, -(%s))', v_a.o_sql, v_b.o_sql); o_kind := 'date';
    elsif v_op = '*' then
      o_sql := format('(%s * %s)', v_a.o_sql, v_b.o_sql);
      o_kind := case when 'money' in (v_a.o_kind, v_b.o_kind) then 'money' else 'number' end;
    elsif v_op = '/' then
      o_sql := format('(%s / nullif(%s, 0))', v_a.o_sql, v_b.o_sql); o_kind := v_a.o_kind;
    else
      o_sql := format('(%s %s %s)', v_a.o_sql, v_op, v_b.o_sql); o_kind := v_a.o_kind;
    end if;
  elsif p_node ? 'fn' then
    v_fn := p_node ->> 'fn';
    for e in select x from jsonb_array_elements(p_node -> 'args') x loop
      select * into v_r from private.erp_formula_expr(p_company, e, p_alias, p_depth);
      v_args := v_args || v_r.o_sql; v_kinds := v_kinds || v_r.o_kind;
    end loop;
    if v_fn = 'TODAY' then o_sql := '(' || c_today || ')'; o_kind := 'date';
    elsif v_fn = 'DAYS' then
      o_sql := format('((%s) - %s)::numeric', v_args[1], c_today); o_kind := 'number';
    elsif v_fn = 'WORKDAYS' then
      o_sql := format('private.erp_workdays(%L::uuid, %s, %s)::numeric', p_company, c_today, v_args[1]); o_kind := 'number';
    elsif v_fn = 'ROUND' then
      v_n := ((p_node -> 'args' -> 1 ->> 'n')::numeric)::int;
      o_sql := format('round(%s, %s)', v_args[1], v_n); o_kind := v_kinds[1];
    elsif v_fn = 'ABS' then o_sql := format('abs(%s)', v_args[1]); o_kind := v_kinds[1];
    elsif v_fn in ('MIN', 'MAX') then
      o_sql := format('%s(%s)', case when v_fn = 'MIN' then 'least' else 'greatest' end, array_to_string(v_args, ', '));
      o_kind := v_kinds[1];
    else o_sql := 'null::numeric'; o_kind := 'number';
    end if;
  else
    o_sql := 'null::numeric'; o_kind := 'number';
  end if;
end; $_$;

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
      select f.name_fa into v_nm from public.erp_fields f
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
    perform private.erp_invalid('bad_formula', p_self, null, array['bad_kind', 'field', v_f.name_fa, v_f.type]);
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
            (select f.name_fa from public.erp_fields f where f.id = (v_l ->> 'c')::uuid),
            (select f.name_fa from public.erp_fields f where f.id = (v_r ->> 'c')::uuid)]);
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
              (select f.name_fa from public.erp_fields f where f.id = nullif(v_cs[1], '')::uuid),
              (select f.name_fa from public.erp_fields f where f.id = nullif(v_cs[v_j], '')::uuid)]);
          end if;
        end loop;
        return jsonb_build_object('k', 'money', 'c', nullif(v_cs[1], ''));
      end if;
    end if;
  end if;
  perform private.erp_invalid('bad_formula', p_self, null, array['bad_args', v_fn]);
  return null;
end; $$;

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
                          where lk.table_id = p_table and lk.type = 'lookup' and tg.type in ('person', 'created_by', 'updated_by')));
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
                                 when 'string' then jsonb_build_array(e->'cells'->(f.id::text)) else '[]'::jsonb end) pv(v)
                        union
                        select e ->> 'created_by' from jsonb_array_elements(p_rows) e where e ->> 'created_by' is not null
                        union
                        select e ->> 'updated_by' from jsonb_array_elements(p_rows) e where e ->> 'updated_by' is not null);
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
                          where f.table_id = p_table and f.type in ('link', 'lookup', 'rollup', 'formula') and f.id::text = (t.e ->> 'field'))),
      '[]'::jsonb));
  end if;
  if jsonb_typeof(p_prefs #> '{filter,conds}') = 'array' then
    v_out := jsonb_set(v_out, '{filter,conds}', coalesce((select jsonb_agg(t.e order by t.o)
        from jsonb_array_elements(p_prefs #> '{filter,conds}') with ordinality t(e, o)
       where not exists (select 1 from public.erp_fields f
                          where f.table_id = p_table and f.type in ('lookup', 'rollup', 'formula') and f.id::text = (t.e ->> 'field'))
         and not exists (select 1 from public.erp_fields f
                          where f.table_id = p_table and f.type = 'person' and f.id::text = (t.e ->> 'field')
                            and (t.e ->> 'op') = 'all_of' and coalesce(f.config ->> 'multiple', 'false') <> 'true')),
      '[]'::jsonb));
  end if;
  if jsonb_typeof(p_prefs -> 'shown') = 'array' then
    v_out := jsonb_set(v_out, '{shown}', coalesce((select jsonb_agg(t.e order by t.o)
        from (select x.e, min(x.o) as o from jsonb_array_elements(p_prefs -> 'shown') with ordinality x(e, o)
               where jsonb_typeof(x.e) = 'string' group by x.e) t
       where exists (select 1 from public.erp_fields f
                      where f.table_id = p_table and f.active and f.id::text = (t.e #>> '{}')
                        and f.type in ('created_at', 'created_by', 'updated_at', 'updated_by'))),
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
      when 'email' then format('((r.cells ->> %s) collate "fa-IR-x-icu")', v_k)
      when 'url' then format('((r.cells ->> %s) collate "fa-IR-x-icu")', v_k)
      when 'phone' then format('((r.cells ->> %s) collate "fa-IR-x-icu")', v_k)
      when 'percent' then format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c)
      when 'duration' then format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c)
      when 'rating' then format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c)
      when 'created_at' then 'r.created_at'
      when 'updated_at' then 'r.updated_at'
      when 'created_by' then '(select p.full_name collate "fa-IR-x-icu" from public.profiles p where p.id = r.created_by)'
      when 'updated_by' then '(select p.full_name collate "fa-IR-x-icu" from public.profiles p where p.id = r.updated_by)'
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
    AS $_$
declare v_s text := lower(btrim(coalesce(p_search, ''))); f record; v_ids text[]; v_parts text[] := '{}';
begin
  if v_s = '' then return 'true'; end if;
  v_parts := v_parts || format('strpos(r.auto_no::text, %L) > 0', v_s);
  for f in select * from public.erp_fields x where x.table_id = p_table and x.active loop
    if f.type in ('text', 'long_text', 'email', 'url', 'phone') then
      v_parts := v_parts || format('strpos(lower(r.cells ->> %L), %L) > 0', f.id::text, v_s);
      if f.type = 'phone' then
        v_parts := v_parts || format('strpos(lower(r.cells ->> %L), %L) > 0', f.id::text,
          translate(v_s, '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789'));
      end if;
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
end; $_$;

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
      when 'email' then array['contains','not_contains','is','is_not','empty','not_empty']
      when 'url' then array['contains','not_contains','is','is_not','empty','not_empty']
      when 'phone' then array['contains','not_contains','is','is_not','empty','not_empty']
      when 'percent' then array['eq','ne','lt','lte','gt','gte','empty','not_empty']
      when 'duration' then array['eq','ne','lt','lte','gt','gte','empty','not_empty']
      when 'rating' then array['eq','ne','lt','lte','gt','gte','empty','not_empty']
      when 'created_at' then array['is','before','after','on_or_before','on_or_after']
      when 'updated_at' then array['is','before','after','on_or_before','on_or_after']
      when 'created_by' then array['any_of','none_of','me','empty','not_empty']
      when 'updated_by' then array['any_of','none_of','me','empty','not_empty']
    end;
    if v_ops is null then perform private.erp_invalid('bad_query', v_f.id); end if;
    if not (v_op = any(v_ops)) then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_c := case when v_f.type in ('created_by', 'updated_by') then 'r.' || v_f.type
                else format('(r.cells -> %L)', v_f.id::text) end;
    if v_op in ('empty', 'not_empty', 'checked', 'not_checked', 'me') then
      v_kind := 'none';
    elsif v_f.type in ('text', 'long_text', 'email', 'url', 'phone') then v_kind := 'text';
    elsif v_f.type in ('number', 'money', 'auto_number', 'percent', 'duration', 'rating') then v_kind := 'num';
    elsif v_f.type in ('date', 'created_at', 'updated_at') then v_kind := 'date';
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
        when 'me' then case when v_f.type in ('created_by', 'updated_by') then format('(%s = %L::uuid)', v_c, v_me::text)
                            else format('(%s ? %L)', v_c, v_me::text) end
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
             when v_f.type = 'percent' then format('((case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end) * 100)', v_c, v_c)
             else format('(case when jsonb_typeof(%s) = ''number'' then (%s)::numeric end)', v_c, v_c) end,
        v_cmp, v_val #>> '{}');
    elsif v_kind = 'date' then
      v_cmp := case v_op when 'is' then '=' when 'before' then '<' when 'after' then '>'
                         when 'on_or_before' then '<=' else '>=' end;
      if v_f.type in ('created_at', 'updated_at') then
        v_frag := format('((r.%I at time zone interval ''+03:30'')::date %s %L::date)', v_f.type, v_cmp, v_val #>> '{}');
      else
        v_frag := format('((%s #>> ''{}'') %s %L)', v_c, v_cmp, v_val #>> '{}');
      end if;
    else
      v_arr := format('%L::text[]', (select array_agg(x #>> '{}')::text from jsonb_array_elements(v_val) x));
      if v_f.type = 'currency' then v_c := format('(%s -> ''c'')', v_c); end if;
      if v_f.type in ('created_by', 'updated_by') then
        v_frag := case v_op
          when 'any_of' then format('(%s::text = any(%s))', v_c, v_arr)
          when 'none_of' then format('(%s is null or not (%s::text = any(%s)))', v_c, v_c, v_arr)
        end;
      else
      v_frag := case v_op
        when 'any_of' then format('(%s ?| %s)', v_c, v_arr)
        when 'all_of' then format('(%s ?& %s)', v_c, v_arr)
        when 'none_of' then format('(%s is null or not (%s ?| %s))', v_c, v_c, v_arr)
      end;
      end if;
    end if;
    if v_frag is null then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_parts := v_parts || ('(' || v_frag || ')');
  end loop;
  if coalesce(array_length(v_parts, 1), 0) = 0 then return 'true'; end if;
  return '(' || array_to_string(v_parts, case v_mode when 'or' then ' or ' else ' and ' end) || ')';
end; $_$;

create or replace function public.app_erp_save_grid_prefs(p_table uuid, p jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_h jsonb; v_w jsonb; v_sh jsonb; k text; v_n numeric; v_ok int; v_clean jsonb;
begin
  if not private.erp_can(p_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_query'); end if;
  p := private.erp_prefs_clean(p_table, p);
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
  v_sh := coalesce(p->'shown', '[]'::jsonb);
  if jsonb_typeof(v_sh) <> 'array' then perform private.erp_invalid('bad_query'); end if;
  v_clean := jsonb_build_object('sort', coalesce(p->'sort', '[]'::jsonb),
    'filter', coalesce(p->'filter', '{"mode":"and","conds":[]}'::jsonb), 'hidden', v_h, 'widths', v_w, 'shown', v_sh);
  insert into public.erp_grid_prefs(user_id, table_id, prefs) values (auth.uid(), p_table, v_clean)
    on conflict (user_id, table_id) do update set prefs = excluded.prefs, updated_at = now();
end; $$;

create or replace function public.app_erp_table(p_table uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_build boolean; v_prefs jsonb; v_fields jsonb;
  v_def jsonb := '{"sort":[],"filter":{"mode":"and","conds":[]},"hidden":[],"widths":{},"shown":[]}'::jsonb;
begin
  if not private.erp_can(p_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  v_build := private.erp_can_build();
  select coalesce(jsonb_agg(case when f.active or v_build then private.erp_field_json(f.id)
                                 else jsonb_build_object('id', f.id, 'name_fa', f.name_fa, 'name_en', f.name_en,
                                        'type', f.type, 'active', false) end
                            order by f.position, f.created_at, f.id), '[]'::jsonb) into v_fields
    from public.erp_fields f where f.table_id = p_table;
  select v_def || g.prefs into v_prefs from public.erp_grid_prefs g where g.user_id = auth.uid() and g.table_id = p_table;
  return private.erp_table_json(p_table)
    || jsonb_build_object('access', case when private.erp_can(p_table, 'edit') then 'edit'
                                         when private.erp_can(p_table, 'form') then 'form' else 'view' end,
         'fields', v_fields, 'prefs', private.erp_prefs_clean(p_table, coalesce(v_prefs, v_def)), 'build', v_build,
         'linked', private.erp_linked_defs(p_table),
         'auto_seq', (select t.auto_seq from public.erp_tables t where t.id = p_table),
         'has_rows', exists (select 1 from public.erp_rows r where r.table_id = p_table));
end; $$;


create or replace function private.erp_tidy(p_type text, p_s text) RETURNS text
    LANGUAGE plpgsql IMMUTABLE
    SET search_path TO ''
    AS $_$
declare v text := regexp_replace(coalesce(p_s, ''), '^\s+|\s+$', '', 'g');
begin
  if p_type = 'email' then
    -- strict addr-spec: no ? & , = # % (they would inject mailto: parameters)
    if char_length(v) > 254 or v !~ '^[A-Za-z0-9._+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$' then return null; end if;
    return v;
  elsif p_type = 'url' then
    if v !~* '^https?://' then
      -- another scheme is refused; "host:8080" and "localhost:3000" (a digit after the colon) are host:port, not a scheme
      if v ~ '^[A-Za-z][A-Za-z0-9+.-]*:([^0-9]|$)' then return null; end if;
      v := 'https://' || v;
    end if;
    if char_length(v) > 2000 or v ~ '[[:space:]]' or v !~* '^https?://[^/?#:@[:space:]]+' then return null; end if;
    return v;
  elsif p_type = 'phone' then
    v := translate(v, '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789');
    if v !~ '^\+?[0-9 ()-]+$' or char_length(regexp_replace(v, '[^0-9]', '', 'g')) not between 4 and 20 then return null; end if;
    return v;
  end if;
  return null;
end; $_$;
