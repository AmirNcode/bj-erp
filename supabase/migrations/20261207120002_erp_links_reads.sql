-- ERP tables engine (FR-102 b) Task 3: computed link / lookup / rollup values, linked defs, picker, row links,
-- history refs, link filters. Forward-only; every function it redefines keeps its latest behaviour (schema.sql).

-- ================================================================ erp_computed
-- {row_id: {field_id: value}} for every ACTIVE link / lookup / rollup field of p_table, over the given rows:
-- one statement per field for the whole page (spec C3). Reads only live edges and live linked rows.
create or replace function private.erp_computed(p_table uuid, p_rows uuid[]) returns jsonb
  language plpgsql stable security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_out jsonb := '{}'::jsonb; v_part jsonb;
  f public.erp_fields; v_lf public.erp_fields; v_tf public.erp_fields; v_pf public.erp_fields;
  v_tt uuid; v_efield uuid; v_key text; v_oth text; v_ord text; v_owner boolean;
  v_from1 text; v_from2 text; v_lat text; v_rx text; v_cx text; v_cw text; v_val text; v_item text; v_agg text; v_dec int;
  v_fn text; v_cf text; v_show boolean; v_nv text; v_sql text;
begin
  if v_co is null or coalesce(array_length(p_rows, 1), 0) = 0 then return '{}'::jsonb; end if;
  for f in select x.* from public.erp_fields x
            where x.table_id = p_table and x.company_id = v_co and x.active and x.type in ('link', 'lookup', 'rollup')
            order by x.position, x.id loop
    v_part := null;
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
      v_rx := 'null::numeric';
      if v_tf.id is not null and v_tf.type = 'money' then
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
        if v_tf.type = 'auto_number' then
          v_val := 'to_jsonb(r.auto_no)'; v_cw := ' and r.auto_no is not null';
        else
          v_val := format('(r.cells -> %L::text)', v_tf.id::text); v_cw := format(' and (r.cells -> %L::text) is not null', v_tf.id::text);
        end if;
        v_item := format('jsonb_build_object(''row'', r.id, ''v'', %s)', v_val);
        if v_tf.type = 'money' then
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
                        else format('to_jsonb(count(*) filter (where (r.cells -> %L::text) is not null))', v_tf.id::text) end;
          v_sql := format($f$
            select jsonb_object_agg(u.k::text, coalesce(x.val, to_jsonb(0)))
              from unnest($1) as u(k)
              left join (select %1$s as k, %2$s as val %3$s%4$s%5$s group by %1$s) x on x.k = u.k$f$,
            v_key, v_agg, v_from1, v_from2, v_cw);
        elsif v_fn = 'sum' and v_tf.type = 'money' then
          v_sql := format($f$
            select jsonb_object_agg(z.k::text, jsonb_build_object('subtotals', z.subs, 'rial', z.rial, 'missing_rate', z.miss))
              from (select g.k,
                           jsonb_agg(jsonb_build_object('c', to_jsonb(g.c), 'amount', to_jsonb(trim_scale(g.s)))
                                     order by (g.c is null), cu.position, g.c) as subs,
                           case when %5$s and sum(g.n) = sum(g.nr) then to_jsonb(sum(g.rs)::text) else 'null'::jsonb end as rial,
                           (%5$s and sum(g.n) <> sum(g.nr)) as miss
                      from (select %1$s as k, (r.cells #>> array[%2$L::text, 'c']) as c,
                                   sum((r.cells ->> %3$L::text)::numeric) as s, count(*) as n, count(m.rial) as nr, sum(m.rial) as rs
                              %4$s and jsonb_typeof(r.cells -> %3$L::text) = 'number'%6$s group by 1, 2) g
                      left join public.erp_currencies cu on cu.company_id = %7$L and cu.id::text = g.c
                     group by g.k) z$f$,
            v_key, v_cf, v_tf.id::text, v_from1 || v_lat || v_from2, v_show::text, v_cw, v_co::text);
        else
          v_nv := format('(case when jsonb_typeof(r.cells -> %1$L::text) = ''number'' then (r.cells ->> %1$L::text)::numeric end)', v_tf.id::text);
          v_agg := case
            when v_tf.type = 'auto_number' then format('to_jsonb(%s(r.auto_no))', v_fn)
            when v_tf.type = 'date' then format('to_jsonb(%s(case when jsonb_typeof(r.cells -> %L::text) = ''string'' then r.cells ->> %L::text end))',
              v_fn, v_tf.id::text, v_tf.id::text)
            when v_fn = 'avg' then format('to_jsonb(trim_scale(round(avg(%s), %s)))', v_nv, v_dec)
            else format('to_jsonb(trim_scale(%s(%s)))', v_fn, v_nv) end;
          v_sql := format($f$
            select jsonb_object_agg(x.k::text, x.val)
              from (select %1$s as k, %2$s as val %3$s%4$s%5$s group by %1$s) x where x.val is not null$f$,
            v_key, v_agg, v_from1, v_from2, v_cw);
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
end; $$;

-- a row as every write and read returns it: the plain row plus its computed values
create or replace function private.erp_row_out(r public.erp_rows) returns jsonb
  language sql stable security definer set search_path to '' as $$
  select private.erp_row_json(r)
    || coalesce((select jsonb_build_object('computed', c.v)
                   from (select private.erp_computed(r.table_id, array[r.id]) -> r.id::text as v) c
                  where c.v is not null and c.v <> '{}'::jsonb), '{}'::jsonb);
$$;

-- people shown through lookups of person fields (the table's own person cells come from erp_people_of)
create or replace function private.erp_people_computed(p_table uuid, p_comp jsonb) returns jsonb
  language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_object_agg(p.id::text, jsonb_build_object('id', p.id, 'full_name', p.full_name, 'active', p.active)), '{}'::jsonb)
    from public.profiles p
   where p.company_id = private.erp_company()
     and p.id::text in (
       select it ->> 'v'
         from jsonb_each(coalesce(p_comp, '{}'::jsonb)) r
         cross join lateral jsonb_each(r.value) fv
         cross join lateral jsonb_array_elements(case when jsonb_typeof(fv.value) = 'array' then fv.value else '[]'::jsonb end) it
        where fv.key in (select lk.id::text from public.erp_fields lk
                           join public.erp_fields tg on tg.id = (lk.config ->> 'target_field_id')::uuid
                          where lk.table_id = p_table and lk.type = 'lookup' and tg.type = 'person'));
$$;

-- ================================================================ linked table defs
-- for every table an ACTIVE link field of p_table reaches: its primary field plus every field a lookup / rollup /
-- condition of p_table reads through that link
create or replace function private.erp_linked_defs(p_table uuid) returns jsonb
  language sql stable security definer set search_path to '' as $$
  with l as (
    select f.id as lid, (f.config ->> 'target_table_id')::uuid as tt
      from public.erp_fields f
     where f.table_id = p_table and f.company_id = private.erp_company() and f.type = 'link' and f.active),
  need as (
    select l.tt, t.primary_field_id as fid from l join public.erp_tables t on t.id = l.tt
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

-- sort / filter entries a grid may no longer hold: lookup / rollup in either, link in a sort
create or replace function private.erp_prefs_clean(p_table uuid, p_prefs jsonb) returns jsonb
  language plpgsql stable security definer set search_path to '' as $$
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
                          where f.table_id = p_table and f.type in ('lookup', 'rollup') and f.id::text = (t.e ->> 'field'))),
      '[]'::jsonb));
  end if;
  return v_out;
end; $$;

-- ================================================================ app_erp_link_options
create or replace function public.app_erp_link_options(p_field uuid, p_search text default '', p_offset integer default 0,
    p_limit integer default 20, p_row uuid default null, p_linked_only boolean default false) returns jsonb
  language plpgsql stable security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_f public.erp_fields; v_pf public.erp_fields; v_key text := private.erp_name_key(p_search);
  v_k text; v_owner boolean; v_efield uuid; v_rc text; v_oc text; v_eord text; v_ord text; v_where text := ''; v_items jsonb;
  v_more boolean; v_tt uuid;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_f from public.erp_fields f where f.id = p_field and f.company_id = v_co and f.type = 'link' and f.active;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if char_length(coalesce(p_search, '')) > 200 or p_offset is null or p_offset < 0 or p_limit is null or p_limit not between 1 and 50 then
    perform private.erp_invalid('bad_value', p_field); end if;
  if coalesce(p_linked_only, false) and p_row is null then perform private.erp_invalid('bad_value', p_field); end if;
  if p_row is not null and not exists (select 1 from public.erp_rows r where r.id = p_row and r.company_id = v_co
       and r.table_id = v_f.table_id and r.deleted_at is null) then
    raise exception 'erp: not found' using errcode = 'P0002'; end if;
  v_tt := (v_f.config ->> 'target_table_id')::uuid;
  select p.* into v_pf from public.erp_fields p join public.erp_tables t on t.primary_field_id = p.id where t.id = v_tt;
  v_k := v_pf.id::text;
  v_owner := coalesce((v_f.config ->> 'owner')::boolean, false);
  if v_owner then
    v_efield := v_f.id; v_rc := 'from_row'; v_oc := 'to_row'; v_eord := 'l.position, l.created_at, l.to_row';
  else
    v_efield := (v_f.config ->> 'reverse_field_id')::uuid; v_rc := 'to_row'; v_oc := 'from_row'; v_eord := 'l.created_at, l.from_row';
  end if;
  v_ord := case v_pf.type
    when 'auto_number' then 'r.auto_no'
    when 'number' then format('(case when jsonb_typeof(r.cells -> %L) = ''number'' then (r.cells ->> %L)::numeric end)', v_k, v_k)
    when 'date' then format('((r.cells ->> %L) collate "C")', v_k)
    else format('((r.cells ->> %L) collate "fa-IR-x-icu")', v_k) end;
  if v_key <> '' then
    v_where := format(' and (strpos(private.erp_name_key(coalesce(r.cells ->> %L, '''')), %L) > 0 or strpos(coalesce(r.auto_no::text, ''''), %L) > 0)',
      v_k, v_key, v_key);
  end if;
  if coalesce(p_linked_only, false) then
    v_where := v_where || ' and l.id is not null';
    v_ord := v_eord || ', r.id';
  else
    v_ord := v_ord || ' asc nulls last, r.id';
  end if;
  execute format($f$
    select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'p', coalesce(q.pv, 'null'::jsonb), 'linked', q.linked) %1$s order by q.o), '[]'::jsonb)
      from (select r.id, r.cells -> %2$L as pv, r.auto_no, (l.id is not null) as linked, row_number() over (order by %3$s) as o
              from public.erp_rows r
              left join public.erp_links l on l.field_id = %4$L and l.%5$s = %6$L::uuid and l.%7$s = r.id and l.deleted_at is null
             where r.table_id = %8$L and r.company_id = %9$L and r.deleted_at is null%10$s
             order by %3$s offset %11$s limit %12$s) q$f$,
    case when v_pf.type = 'auto_number' then '|| jsonb_build_object(''auto_no'', q.auto_no)' else '' end,
    v_k, v_ord, v_efield::text, v_rc, p_row::text, v_oc, v_tt::text, v_co::text, v_where, p_offset, p_limit + 1)
    into v_items;
  v_more := jsonb_array_length(v_items) > p_limit;
  if v_more then v_items := v_items - p_limit; end if;
  return jsonb_build_object('rows', v_items, 'more', v_more);
end; $$;

-- ================================================================ app_erp_row_links
-- before a delete: who links to these rows. One group per opposite link field (active or retired) pointing at a row.
create or replace function public.app_erp_row_links(p_ids uuid[]) returns jsonb
  language plpgsql stable security definer set search_path to '' as $$
declare v_co uuid := private.erp_company(); v_ids uuid[]; v_found int; v_tables int; v_table uuid;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select coalesce(array_agg(distinct x), '{}') into v_ids from unnest(p_ids) as u(x) where x is not null;
  if coalesce(array_length(v_ids, 1), 0) = 0 then return '{}'::jsonb; end if;
  if array_length(v_ids, 1) > 500 then perform private.erp_invalid('bad_value'); end if;
  select count(*), count(distinct r.table_id), min(r.table_id::text)::uuid into v_found, v_tables, v_table
    from public.erp_rows r where r.id = any(v_ids) and r.company_id = v_co and r.deleted_at is null;
  if v_found < array_length(v_ids, 1) then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_tables <> 1 or not private.erp_can(v_table, 'view') then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  return coalesce((
    with s as (
      select l.to_row as x, l.field_id as gf, l.from_row as o,
             row_number() over (partition by l.to_row, l.field_id order by l.created_at, l.from_row) as rn,
             count(*) over (partition by l.to_row, l.field_id) as tot
        from public.erp_links l join public.erp_rows ro on ro.id = l.from_row and ro.deleted_at is null
       where l.to_row = any(v_ids) and l.deleted_at is null and l.company_id = v_co
      union all
      select l.from_row, (f.config ->> 'reverse_field_id')::uuid, l.to_row,
             row_number() over (partition by l.from_row, l.field_id order by l.position, l.created_at, l.to_row),
             count(*) over (partition by l.from_row, l.field_id)
        from public.erp_links l
        join public.erp_fields f on f.id = l.field_id
        join public.erp_rows ro on ro.id = l.to_row and ro.deleted_at is null
       where l.from_row = any(v_ids) and l.deleted_at is null and l.company_id = v_co),
    g as (
      select s.x, gfl.id as gf, gfl.name_fa as fnf, gfl.name_en as fne, gt.id as tid, gt.name_fa as tnf, gt.name_en as tne,
             gt.primary_field_id as pf, max(s.tot) as tot,
             jsonb_agg(jsonb_build_object('id', ro.id, 'p', coalesce(ro.cells -> pfx.id::text, 'null'::jsonb))
                       || case when pfx.type = 'auto_number' then jsonb_build_object('auto_no', ro.auto_no) else '{}'::jsonb end
                       order by s.rn) filter (where s.rn <= 5) as rws
        from s
        join public.erp_fields gfl on gfl.id = s.gf
        join public.erp_tables gt on gt.id = gfl.table_id
        join public.erp_fields pfx on pfx.id = gt.primary_field_id
        join public.erp_rows ro on ro.id = s.o
       group by s.x, gfl.id, gfl.name_fa, gfl.name_en, gt.id, gt.name_fa, gt.name_en, gt.primary_field_id)
    select jsonb_object_agg(q.x::text, q.groups)
      from (select g.x,
                   jsonb_agg(jsonb_build_object('field_id', g.gf, 'field_name_fa', g.fnf, 'field_name_en', g.fne,
                     'table_id', g.tid, 'table_name_fa', g.tnf, 'table_name_en', g.tne,
                     'primary', private.erp_field_json(g.pf), 'total', g.tot, 'rows', g.rws,
                     'via', coalesce((select jsonb_agg(jsonb_build_object('field_id', v.id, 'name_fa', v.name_fa, 'name_en', v.name_en,
                                                                          'type', v.type) order by v.position, v.id)
                                        from public.erp_fields v
                                       where v.table_id = g.tid and v.active and v.type in ('lookup', 'rollup')
                                         and v.config ->> 'link_field_id' = g.gf::text), '[]'::jsonb))
                     order by g.tnf, g.fnf) as groups
              from g group by g.x) q), '{}'::jsonb);
end; $$;

-- ================================================================ grants (new functions)
revoke all on function private.erp_computed(uuid, uuid[]), private.erp_people_computed(uuid, jsonb),
  private.erp_linked_defs(uuid), private.erp_prefs_clean(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.app_erp_link_options(uuid, text, integer, integer, uuid, boolean),
  public.app_erp_row_links(uuid[]) from public, anon;
grant execute on function public.app_erp_link_options(uuid, text, integer, integer, uuid, boolean),
  public.app_erp_row_links(uuid[]) to authenticated;

-- ================================================================ redefined: query rules, grid prefs, table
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
  if not found or v_f.type in ('lookup', 'rollup') then perform private.erp_invalid('bad_query'); end if;
  return v_f;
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
      when 'person' then format('(select p.full_name collate "fa-IR-x-icu" from public.profiles p where p.id::text = (r.cells ->> %s))', v_k)
      when 'currency' then format('(select cu.position from public.erp_currencies cu where cu.company_id = %L and cu.id::text = (%s ->> ''c''))',
        v_f.company_id::text, v_c)
    end;
    if v_e is null then perform private.erp_invalid('bad_query', v_f.id); end if;
    v_parts := v_parts || (v_e || ' ' || v_dir || ' nulls last');
  end loop;
  return array_to_string(v_parts, ', ');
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
      when 'person' then array['any_of','none_of','me','empty','not_empty']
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
        when 'me' then format('%s = %L::jsonb', v_c, to_jsonb(v_me::text)::text)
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

create or replace function public.app_erp_save_grid_prefs(p_table uuid, p jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare v_h jsonb; v_w jsonb; k text; v_n numeric; v_ok int; v_clean jsonb;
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
  v_clean := jsonb_build_object('sort', coalesce(p->'sort', '[]'::jsonb),
    'filter', coalesce(p->'filter', '{"mode":"and","conds":[]}'::jsonb), 'hidden', v_h, 'widths', v_w);
  insert into public.erp_grid_prefs(user_id, table_id, prefs) values (auth.uid(), p_table, v_clean)
    on conflict (user_id, table_id) do update set prefs = excluded.prefs, updated_at = now();
end; $$;

create or replace function public.app_erp_table(p_table uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_build boolean; v_prefs jsonb; v_fields jsonb;
  v_def jsonb := '{"sort":[],"filter":{"mode":"and","conds":[]},"hidden":[],"widths":{}}'::jsonb;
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
    || jsonb_build_object('access', case when private.erp_can(p_table, 'edit') then 'edit' else 'view' end,
         'fields', v_fields, 'prefs', private.erp_prefs_clean(p_table, coalesce(v_prefs, v_def)), 'build', v_build,
         'linked', private.erp_linked_defs(p_table));
end; $$;

-- ================================================================ app_erp_row (L4: any ERP reader)
create or replace function public.app_erp_row(p_row uuid) returns jsonb
  language plpgsql stable security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_r public.erp_rows; v_j jsonb; v_t public.erp_tables; v_retired boolean;
begin
  if v_co is null or not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  select * into v_r from public.erp_rows r where r.id = p_row and r.company_id = v_co;
  if not found or v_r.deleted_at is not null then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  select * into v_t from public.erp_tables t where t.id = v_r.table_id;
  select (v_t.retired_at is not null or m.retired_at is not null) into v_retired from public.erp_modules m where m.id = v_t.module_id;
  v_j := private.erp_row_out(v_r);
  return jsonb_build_object('row', v_j,
    'people', private.erp_people_of(v_r.table_id, jsonb_build_array(v_j))
              || private.erp_people_computed(v_r.table_id, jsonb_build_object(v_r.id::text, coalesce(v_j -> 'computed', '{}'::jsonb))),
    'table', jsonb_build_object('id', v_t.id, 'module_id', v_t.module_id, 'name_fa', v_t.name_fa, 'name_en', v_t.name_en,
      'retired', v_retired, 'primary_field_id', v_t.primary_field_id, 'schema_version', v_t.schema_version,
      'fields', (select coalesce(jsonb_agg(private.erp_field_json(f.id) order by f.position, f.created_at, f.id), '[]'::jsonb)
                   from public.erp_fields f where f.table_id = v_t.id and f.active)),
    'can_edit', private.erp_can(v_t.id, 'edit') and not v_retired,
    'linked', private.erp_linked_defs(v_t.id));
end; $$;

-- ================================================================ app_erp_row_history (L4: any ERP reader; link entries carry refs)
create or replace function public.app_erp_row_history(p_row uuid, p_before_seq bigint default null, p_limit integer default 50)
    returns jsonb
  language plpgsql stable security definer set search_path to '' as $$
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
      left join public.erp_fields lf on lf.id = h.field_id and lf.company_id = v_co), '[]'::jsonb);
end; $$;

-- ================================================================ app_erp_rows (computed merged once per page)
create or replace function public.app_erp_rows(p_table uuid, p_query jsonb) returns jsonb
  language plpgsql stable security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); q jsonb := coalesce(p_query, '{}'::jsonb); v_limit int := 50; v_offset bigint := 0;
  v_search text := ''; v_where text; v_order text; v_sch text; v_base text; v_total bigint; v_rows jsonb; v_n numeric;
  v_ids uuid[]; v_comp jsonb;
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
  return jsonb_build_object('rows', v_rows, 'total', v_total,
    'people', private.erp_people_of(p_table, v_rows) || private.erp_people_computed(p_table, v_comp));
end; $$;
