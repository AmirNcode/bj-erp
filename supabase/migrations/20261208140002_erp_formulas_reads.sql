-- ERP tables engine (FR-102 c) Task 2: formula values on read (computed, lookups and rollups over formulas), linked defs,
-- query / prefs refusals, and the expanded-size cap (1000 nodes) on formula references.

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
            when v_tf.type = 'date' then format('to_jsonb(%s(case when jsonb_typeof(r.cells -> %L::text) = ''string'' then r.cells ->> %L::text end))',
              v_fn, v_tf.id::text, v_tf.id::text)
            when v_fn = 'avg' then format('to_jsonb(trim_scale(round(avg(%s), %s)))', v_nv, v_dec)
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

create or replace function private.erp_linked_defs(p_table uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  with recursive l as (
    select f.id as lid, (f.config ->> 'target_table_id')::uuid as tt
      from public.erp_fields f
     where f.table_id = p_table and f.company_id = private.erp_company() and f.type = 'link' and f.active),
  -- every field a looked-up / rolled-up formula reads, through formulas it reads (5 levels), so the browser can rebuild text and format values
  rd(tt, fid, d) as (
    select l.tt, y::uuid, 1
      from l join public.erp_fields f on f.table_id = p_table and f.active and f.type in ('lookup', 'rollup')
                                       and f.config ->> 'link_field_id' = l.lid::text
      join public.erp_fields g on g.id = (case when jsonb_typeof(f.config -> 'target_field_id') = 'string'
                                               then (f.config ->> 'target_field_id')::uuid end)
                              and g.table_id = l.tt and g.type = 'formula' and g.active
      cross join lateral jsonb_array_elements_text(coalesce(g.config -> 'reads', '[]'::jsonb)) y
    union all
    select rd.tt, y::uuid, rd.d + 1
      from rd join public.erp_fields g on g.id = rd.fid and g.table_id = rd.tt and g.type = 'formula' and g.active
      cross join lateral jsonb_array_elements_text(coalesce(g.config -> 'reads', '[]'::jsonb)) y
     where rd.d < 5),
  need as (
    select l.tt, t.primary_field_id as fid from l join public.erp_tables t on t.id = l.tt
    union
    select rd.tt, rd.fid from rd
    union
    select l.tt, (f.config ->> 'target_field_id')::uuid
      from l join public.erp_fields f on f.table_id = p_table and f.active and f.type in ('lookup', 'rollup')
                                       and f.config ->> 'link_field_id' = l.lid::text
     where jsonb_typeof(f.config -> 'target_field_id') = 'string'
    union
    select l.tt, (c ->> 'field')::uuid
      from l join public.erp_fields f on f.table_id = p_table and f.active and f.type = 'rollup'
                                       and f.config ->> 'link_field_id' = l.lid::text
      cross join lateral jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                   then f.config #> '{condition,conds}' else '[]'::jsonb end) c),
  fl as (
    select distinct n.tt, f.id, f.position, f.created_at
      from need n join public.erp_fields f on f.id = n.fid and f.table_id = n.tt)
  select coalesce(jsonb_object_agg(t.id::text, jsonb_build_object('id', t.id, 'module_id', t.module_id, 'name_fa', t.name_fa,
           'name_en', t.name_en, 'retired', (t.retired_at is not null or m.retired_at is not null),
           'primary_field_id', t.primary_field_id,
           'fields', (select coalesce(jsonb_agg(private.erp_field_json(x.id) order by x.position, x.created_at, x.id), '[]'::jsonb)
                        from fl x where x.tt = t.id))), '{}'::jsonb)
    from (select distinct tt from l) d
    join public.erp_tables t on t.id = d.tt
    join public.erp_modules m on m.id = t.module_id;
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
  return v_out;
end; $$;

create or replace function private.erp_query_field(p_table uuid, p_val jsonb) RETURNS public.erp_fields
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_id uuid; v_f public.erp_fields;
begin
  if jsonb_typeof(p_val) is distinct from 'string' then perform private.erp_invalid('bad_query'); end if;
  begin v_id := (p_val #>> '{}')::uuid;
  exception when invalid_text_representation then perform private.erp_invalid('bad_query'); end;
  select * into v_f from public.erp_fields f where f.id = v_id and f.table_id = p_table and f.active;
  if not found or v_f.type in ('lookup', 'rollup', 'formula') then perform private.erp_invalid('bad_query'); end if;
  return v_f;
end; $$;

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
         from (select coalesce((select f.name_fa from public.erp_fields f where f.id = p_self), '') as name_fa, 0 as o
               union all
               select f.name_fa, t.o from unnest(v_cyc) with ordinality t(x, o) join public.erp_fields f on f.id = t.x) n),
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
    perform private.erp_invalid('bad_formula', p_self, null, array['too_long', 'nodes']); end if;
  -- ... and so does every active formula that reads it (directly or through a chain), with this edit applied
  for v_dep in select d.x from unnest(v_deps) d(x) loop
    if private.erp_formula_expanded((select g.config -> 'ast' from public.erp_fields g where g.id = v_dep), p_self, p_ast) > 1000 then
      perform private.erp_invalid('bad_formula', p_self, null, array['too_long', 'nodes']); end if;
  end loop;

  return jsonb_build_object('kind', v_k ->> 'k', 'reads', to_jsonb(v_reads))
    || case when v_k ->> 'k' = 'money' then jsonb_build_object('currency_field_id', v_k -> 'c') else '{}'::jsonb end;
end; $$;

-- Size of a formula once every formula it reads is inlined in full (each reference counted): nodes of its tree plus, per
-- reference, the expanded size of the referenced formula. Walks level by level with counts per distinct field, so it stays
-- cheap however many references there are. p_over / p_over_ast = a formula whose tree is taken from p_over_ast instead of
-- the stored one (a pending edit). Stops early once past 1000.
create or replace function private.erp_formula_expanded(p_ast jsonb, p_over uuid default null, p_over_ast jsonb default null)
  returns numeric
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_total numeric; v_n numeric; v_ids uuid[]; v_ms numeric[]; i int;
begin
  v_total := (private.erp_formula_shape(p_ast, null, 1))[1];
  select array_agg(q.id), array_agg(q.m) into v_ids, v_ms
    from (select g.id, count(*)::numeric as m
            from unnest(private.erp_formula_reads(p_ast)) r(x)
            join public.erp_fields g on g.id = r.x and g.type = 'formula' and g.active
           group by g.id) q;
  for i in 1..8 loop
    exit when v_ids is null or v_total > 1000;
    select coalesce(sum(l.m * (private.erp_formula_shape(
             case when l.id = p_over then p_over_ast else f.config -> 'ast' end, null, 1))[1]), 0) into v_n
      from unnest(v_ids, v_ms) l(id, m) join public.erp_fields f on f.id = l.id;
    v_total := v_total + v_n;
    exit when v_total > 1000;
    select array_agg(q.id), array_agg(q.m) into v_ids, v_ms
      from (select g.id, sum(l.m) as m
              from unnest(v_ids, v_ms) l(id, m)
              join public.erp_fields f on f.id = l.id
              cross join lateral unnest(private.erp_formula_reads(
                case when l.id = p_over then p_over_ast else f.config -> 'ast' end)) r(x)
              join public.erp_fields g on g.id = r.x and g.type = 'formula' and g.active
             group by g.id) q;
  end loop;
  return v_total;
end; $$;
revoke all on function private.erp_formula_expanded(jsonb, uuid, jsonb) from public, anon, authenticated;

-- erp_formula_sql: refuse compiled text over 200000 characters (a defensive limit behind the 1000-node cap)
create or replace function private.erp_formula_sql(p_field uuid, p_alias text, p_depth integer DEFAULT 0) RETURNS text
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_f public.erp_fields; v_e record; v_k text; v_dec int; v_r text; v_out text;
begin
  if p_alias is null or p_alias !~ '^[a-z]{1,8}$' then perform private.erp_invalid('bad_value'); end if;
  select * into v_f from public.erp_fields f where f.id = p_field and f.type = 'formula' and f.active;
  if not found then return 'null::numeric'; end if;
  v_k := v_f.config ->> 'kind';
  if p_depth > 5 then return case when v_k = 'date' then 'null::date' else 'null::numeric' end; end if;
  select * into v_e from private.erp_formula_expr(v_f.company_id, v_f.config -> 'ast', p_alias, p_depth);
  if v_k = 'date' then
    v_out := format('(%s)', v_e.o_sql);
  else
    v_dec := coalesce((v_f.config ->> 'decimals')::int, 0);
    if v_k = 'money' then
      v_r := format('round(%s, coalesce((select cu.decimals from public.erp_currencies cu where cu.company_id = %L and cu.id::text = (%s.cells #>> array[%L, ''c'']))::int, %s))',
        v_e.o_sql, v_f.company_id, p_alias, v_f.config ->> 'currency_field_id', v_dec);
    else
      v_r := format('round(%s, %s)', v_e.o_sql, v_dec);
    end if;
    v_out := format('(select case when abs(s.v) < 1000000000000000 then s.v end from (select %s as v) s)', v_r);
  end if;
  if char_length(v_out) > 200000 then
    perform private.erp_invalid('bad_formula', p_field, null, array['too_long', 'nodes']); end if;
  return v_out;
end; $_$;
