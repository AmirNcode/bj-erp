-- ERP tables engine (FR-102 c) review fixes:
-- 1. private.erp_date_add: a date outside 0001-01-01 .. 9999-12-31 is empty (was: "date out of range" on every read of the
--    table, e.g. {Deadline} - 100000 - 100000 - ... ; F7 "never an error on read").
-- 2. The expanded-size cap (1000 nodes with every formula it reads inlined) gets its own detail, names = ['too_long',
--    'expanded'] (this formula) or ['too_long', 'expanded', <name_fa of the formula that reads it>] (a dependent would grow
--    past it), instead of 'nodes' (whose sentence says "100 at most"). Same detail from the 200000-character compiler guard.
-- Redefines erp_date_add, erp_formula_check, erp_formula_sql (copied from 20261208140001 / 20261208140002).

create or replace function private.erp_date_add(p_d date, p_n numeric) returns date
  language sql immutable security definer set search_path to ''
as $$
  select case when abs(round(p_n)) <= 100000
               and (p_d - date '0001-01-01') + round(p_n) between 0 and (date '9999-12-31' - date '0001-01-01')
              then p_d + round(p_n)::int end;
$$;
revoke all on function private.erp_date_add(date, numeric) from public, anon, authenticated;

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
    perform private.erp_invalid('bad_formula', p_self, null, array['too_long', 'expanded']); end if;
  -- ... and so does every active formula that reads it (directly or through a chain), with this edit applied
  for v_dep in select d.x from unnest(v_deps) d(x) order by d.x loop
    if private.erp_formula_expanded((select g.config -> 'ast' from public.erp_fields g where g.id = v_dep), p_self, p_ast) > 1000 then
      perform private.erp_invalid('bad_formula', p_self, null,
        array['too_long', 'expanded', (select g.name_fa from public.erp_fields g where g.id = v_dep)]); end if;
  end loop;

  return jsonb_build_object('kind', v_k ->> 'k', 'reads', to_jsonb(v_reads))
    || case when v_k ->> 'k' = 'money' then jsonb_build_object('currency_field_id', v_k -> 'c') else '{}'::jsonb end;
end; $$;
revoke all on function private.erp_formula_check(uuid, uuid, jsonb) from public, anon, authenticated;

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
    perform private.erp_invalid('bad_formula', p_field, null, array['too_long', 'expanded']); end if;
  return v_out;
end; $_$;
revoke all on function private.erp_formula_sql(uuid, text, integer) from public, anon, authenticated;
