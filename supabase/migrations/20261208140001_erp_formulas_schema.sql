-- ERP tables engine (FR-102 c) Task 1: Formula field. Save and validate (private.erp_formula_check), compile to SQL
-- (private.erp_formula_sql), working-day counting, and the protections around a field a formula reads.
-- Forward-only, additions plus redefinitions of: erp_field_users, erp_field_config, app_erp_save_field,
-- app_erp_retire_field, app_erp_change_type, erp_cell(field, jsonb, jsonb), erp_form_items, erp_form_missing.

-- ---------------------------------------------------------------- working days
-- Working days between two dates: (p_from, p_to] counted forward, minus [p_to, p_from) counted backward.
create or replace function private.erp_workdays(p_company uuid, p_from date, p_to date) returns integer
  language sql stable security definer set search_path to ''
as $$
  select case
    when p_company is null or p_from is null or p_to is null or abs(p_to - p_from) > 3660 then null
    when p_to > p_from then (select count(*)::int from generate_series(1, p_to - p_from) g
                              where private.is_working_day(p_company, p_from + g))
    when p_to < p_from then -(select count(*)::int from generate_series(0, p_from - p_to - 1) g
                               where private.is_working_day(p_company, p_to + g))
    else 0 end;
$$;
revoke all on function private.erp_workdays(uuid, date, date) from public, anon, authenticated;

-- date + n whole days (n rounded half away from zero); empty when |n| is past 100000
create or replace function private.erp_date_add(p_d date, p_n numeric) returns date
  language sql immutable security definer set search_path to ''
as $$
  select case when abs(round(p_n)) <= 100000 then p_d + round(p_n)::int end;
$$;
revoke all on function private.erp_date_add(date, numeric) from public, anon, authenticated;

-- ---------------------------------------------------------------- the checker
-- Shape of one node (and everything below it): returns {nodes, depth}; raises bad_formula bad_node.
create or replace function private.erp_formula_shape(p_node jsonb, p_self uuid, p_depth integer) returns integer[]
  language plpgsql stable security definer set search_path to ''
as $$
declare
  v_keys text[]; v_n int := 1; v_d int := p_depth; v_r int[]; e jsonb;
begin
  if p_depth > 200 then perform private.erp_invalid('bad_formula', p_self, null, array['too_long', 'depth']); end if;
  if jsonb_typeof(p_node) is distinct from 'object' then
    perform private.erp_invalid('bad_formula', p_self, null, array['bad_node']); end if;
  select array_agg(k order by k collate "C") into v_keys from jsonb_object_keys(p_node) k;
  if v_keys = array['n'] then
    if jsonb_typeof(p_node -> 'n') is distinct from 'string' or (p_node ->> 'n') !~ '^[0-9]+(\.[0-9]+)?$'
       or char_length(p_node ->> 'n') > 20 then
      perform private.erp_invalid('bad_formula', p_self, null, array['bad_node']); end if;
  elsif v_keys = array['f'] then
    if jsonb_typeof(p_node -> 'f') is distinct from 'string'
       or lower(p_node ->> 'f') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      perform private.erp_invalid('bad_formula', p_self, null, array['bad_node']); end if;
  elsif v_keys = array['a', 'b', 'op'] then
    if jsonb_typeof(p_node -> 'op') is distinct from 'string' or (p_node ->> 'op') not in ('+', '-', '*', '/') then
      perform private.erp_invalid('bad_formula', p_self, null, array['bad_node']); end if;
    v_r := private.erp_formula_shape(p_node -> 'a', p_self, p_depth + 1);
    v_n := v_n + v_r[1]; v_d := greatest(v_d, v_r[2]);
    v_r := private.erp_formula_shape(p_node -> 'b', p_self, p_depth + 1);
    v_n := v_n + v_r[1]; v_d := greatest(v_d, v_r[2]);
  elsif v_keys = array['neg'] then
    v_r := private.erp_formula_shape(p_node -> 'neg', p_self, p_depth + 1);
    v_n := v_n + v_r[1]; v_d := greatest(v_d, v_r[2]);
  elsif v_keys = array['args', 'fn'] then
    if jsonb_typeof(p_node -> 'fn') is distinct from 'string' or jsonb_typeof(p_node -> 'args') is distinct from 'array' then
      perform private.erp_invalid('bad_formula', p_self, null, array['bad_node']); end if;
    for e in select x from jsonb_array_elements(p_node -> 'args') x loop
      v_r := private.erp_formula_shape(e, p_self, p_depth + 1);
      v_n := v_n + v_r[1]; v_d := greatest(v_d, v_r[2]);
    end loop;
  else
    perform private.erp_invalid('bad_formula', p_self, null, array['bad_node']);
  end if;
  return array[v_n, v_d];
end; $$;
revoke all on function private.erp_formula_shape(jsonb, uuid, integer) from public, anon, authenticated;

-- The fields a (shape-checked) tree reads, in reading order, with repeats
create or replace function private.erp_formula_reads(p_node jsonb) returns uuid[]
  language plpgsql stable security definer set search_path to ''
as $$
declare v uuid[] := '{}'; e jsonb;
begin
  if p_node ? 'f' then return array[(p_node ->> 'f')::uuid];
  elsif p_node ? 'op' then return private.erp_formula_reads(p_node -> 'a') || private.erp_formula_reads(p_node -> 'b');
  elsif p_node ? 'neg' then return private.erp_formula_reads(p_node -> 'neg');
  elsif p_node ? 'fn' then
    for e in select x from jsonb_array_elements(p_node -> 'args') x loop v := v || private.erp_formula_reads(e); end loop;
  end if;
  return v;
end; $$;
revoke all on function private.erp_formula_reads(jsonb) from public, anon, authenticated;

-- Kind of a (shape-checked) tree: {"k": number|money|date, "c": currency field id | null}; raises bad_formula
create or replace function private.erp_formula_kind(p_table uuid, p_self uuid, p_node jsonb) returns jsonb
  language plpgsql stable security definer set search_path to ''
as $$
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
    if v_f.type in ('number', 'auto_number') then return jsonb_build_object('k', 'number', 'c', null);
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
revoke all on function private.erp_formula_kind(uuid, uuid, jsonb) from public, anon, authenticated;

-- Validate a tree for a formula field of p_table (p_self = the field's id, fresh on create).
-- Returns {"kind", "currency_field_id" (money only), "reads": [uuid...]}; raises bad_formula.
create or replace function private.erp_formula_check(p_table uuid, p_self uuid, p_ast jsonb) returns jsonb
  language plpgsql stable security definer set search_path to ''
as $$
declare
  v_sh int[]; v_k jsonb; v_reads uuid[]; v_cyc uuid[]; v_below int; v_above int; v_co uuid;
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
  select coalesce(max(u.d), 0) into v_above from u;
  if v_below + v_above > 5 then
    perform private.erp_invalid('bad_formula', p_self, null, array['too_long', 'chain']); end if;

  return jsonb_build_object('kind', v_k ->> 'k', 'reads', to_jsonb(v_reads))
    || case when v_k ->> 'k' = 'money' then jsonb_build_object('currency_field_id', v_k -> 'c') else '{}'::jsonb end;
end; $$;
revoke all on function private.erp_formula_check(uuid, uuid, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------- the compiler
-- One node -> a SQL expression over <alias>.cells / <alias>.auto_no (numeric, or date for date kinds) + its kind.
-- Every id goes in through %L; number literals were regex-checked at save and are cast from a quoted string.
create or replace function private.erp_formula_expr(p_company uuid, p_node jsonb, p_alias text, p_depth integer,
  out o_sql text, out o_kind text) returns record
  language plpgsql stable security definer set search_path to ''
as $$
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
    if v_f.type in ('number', 'money') then
      o_sql := format('(case when jsonb_typeof(%s.cells -> %L) = ''number'' then (%s.cells ->> %L)::numeric end)',
        p_alias, v_id, p_alias, v_id);
      o_kind := v_f.type;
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
end; $$;
revoke all on function private.erp_formula_expr(uuid, jsonb, text, integer) from public, anon, authenticated;

-- A formula's FINISHED value as one SQL expression over <alias> (a row of erp_rows): rounded once on its own
-- outer value (money: the row's currency entry decimals, else the formula's; number: its decimals), then
-- |x| >= 10^15 -> empty. Typed numeric (number / money) or date.
create or replace function private.erp_formula_sql(p_field uuid, p_alias text, p_depth integer default 0) returns text
  language plpgsql stable security definer set search_path to ''
as $$
declare
  v_f public.erp_fields; v_e record; v_k text; v_dec int; v_r text;
begin
  if p_alias is null or p_alias !~ '^[a-z]{1,8}$' then perform private.erp_invalid('bad_value'); end if;
  select * into v_f from public.erp_fields f where f.id = p_field and f.type = 'formula' and f.active;
  if not found then return 'null::numeric'; end if;
  v_k := v_f.config ->> 'kind';
  if p_depth > 5 then return case when v_k = 'date' then 'null::date' else 'null::numeric' end; end if;
  select * into v_e from private.erp_formula_expr(v_f.company_id, v_f.config -> 'ast', p_alias, p_depth);
  if v_k = 'date' then return format('(%s)', v_e.o_sql); end if;
  v_dec := coalesce((v_f.config ->> 'decimals')::int, 0);
  if v_k = 'money' then
    v_r := format('round(%s, coalesce((select cu.decimals from public.erp_currencies cu where cu.company_id = %L and cu.id::text = (%s.cells #>> array[%L, ''c'']))::int, %s))',
      v_e.o_sql, v_f.company_id, p_alias, v_f.config ->> 'currency_field_id', v_dec);
  else
    v_r := format('round(%s, %s)', v_e.o_sql, v_dec);
  end if;
  return format('(select case when abs(s.v) < 1000000000000000 then s.v end from (select %s as v) s)', v_r);
end; $$;
revoke all on function private.erp_formula_sql(uuid, text, integer) from public, anon, authenticated;


-- ---------------------------------------------------------------- erp_field_users
CREATE OR REPLACE FUNCTION private.erp_field_users(p_ids uuid[])
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with ids as (select coalesce(array_agg(v.fid::text), '{}'::text[]) as a from unnest(p_ids) as v(fid)),
  hits as (
    select t.name_fa || ' › ' || f.name_fa as nm, f.id
      from public.erp_fields f join public.erp_tables t on t.id = f.table_id, ids
     where f.company_id = private.erp_company() and f.active
       and ((f.type in ('lookup', 'rollup')
             and (f.config->>'link_field_id' = any(ids.a) or f.config->>'target_field_id' = any(ids.a)
                  or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(f.config #> '{condition,conds}') = 'array'
                                                                     then f.config #> '{condition,conds}' else '[]'::jsonb end) c
                              where c->>'field' = any(ids.a))))
            or (f.type = 'formula' and jsonb_typeof(f.config->'reads') = 'array' and f.config->'reads' ?| ids.a)))
  select array_agg(h.nm order by h.nm collate "C", h.id) from hits h;
$function$

;

-- ---------------------------------------------------------------- erp_field_config
CREATE OR REPLACE FUNCTION private.erp_field_config(p_type text, p_in jsonb, p_old jsonb, p_table uuid, p_self uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
      select array_agg(t.name_fa || ' › ' || f.name_fa order by t.name_fa collate "C", f.id) into v_names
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
                        'checkbox','person','auto_number','formula');
      if not found then perform private.erp_invalid('link_target', p_self); end if;
      -- a formula target counts as its result kind (number / money / date)
      v_tk := case when v_tf.type = 'formula' then v_tf.config->>'kind' else v_tf.type end;
      if (v_fn = 'sum' and v_tk not in ('number', 'money')) or (v_fn = 'avg' and v_tk <> 'number')
         or (v_fn in ('min', 'max') and v_tk not in ('number', 'date', 'auto_number')) then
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
                    when v_fn in ('sum', 'min', 'max') and v_tk = 'number' then coalesce((v_tf.config->>'decimals')::int, 0)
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
end; $function$

;

-- ---------------------------------------------------------------- erp_cell
CREATE OR REPLACE FUNCTION private.erp_cell(p_field public.erp_fields, p_value jsonb, p_old jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_co uuid := private.erp_company(); v_t text := jsonb_typeof(p_value); v_s text; v_n numeric; v_dec int;
  v_d date; v_c uuid; v_r jsonb; v_out jsonb; e jsonb; v_id text; v_ids text[] := '{}'; v_p uuid;
  v_multi boolean; v_keep text[] := '{}';
begin
  if not p_field.active then perform private.erp_invalid('retired', p_field.id); end if;
  if p_field.type in ('link', 'lookup', 'rollup', 'formula') then perform private.erp_invalid('bad_value', p_field.id); end if;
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
end; $function$

;

-- ---------------------------------------------------------------- erp_form_items
CREATE OR REPLACE FUNCTION private.erp_form_items(p_table uuid, p_items jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  it jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb; v_fid uuid; v_f public.erp_fields; v_seen uuid[] := '{}';
  v_hseen text[] := '{}'; v_k text; v_s text; v_t text; v_id text;
begin
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) > 200 then
    perform private.erp_invalid('bad_item'); end if;
  for it in select x from jsonb_array_elements(p_items) x loop
    if jsonb_typeof(it) is distinct from 'object' then perform private.erp_invalid('bad_item'); end if;
    v_t := case when jsonb_typeof(it -> 't') = 'string' then it ->> 't' end;
    if v_t = 'field' then
      v_fid := null;
      if jsonb_typeof(it -> 'field_id') = 'string' then
        begin v_fid := (it ->> 'field_id')::uuid;
        exception when invalid_text_representation then perform private.erp_invalid('bad_item'); end;
      end if;
      if v_fid is null then perform private.erp_invalid('bad_item'); end if;
      select * into v_f from public.erp_fields f where f.id = v_fid and f.table_id = p_table;
      if not found or v_fid = any(v_seen) then perform private.erp_invalid('bad_item', v_fid); end if;
      v_seen := v_seen || v_fid;
      v_n := jsonb_build_object('t', 'field', 'field_id', v_fid);
      foreach v_k in array array['label_fa', 'label_en', 'help_fa', 'help_en'] loop
        if it ? v_k and jsonb_typeof(it -> v_k) <> 'null' then
          if jsonb_typeof(it -> v_k) <> 'string' then perform private.erp_invalid('bad_item', v_fid); end if;
          v_s := btrim(it ->> v_k);
          if char_length(v_s) > (case when v_k like 'label%' then 80 else 500 end) then
            perform private.erp_invalid('bad_item', v_fid); end if;
          if v_s <> '' then v_n := v_n || jsonb_build_object(v_k, v_s); end if;
        end if;
      end loop;
      if it ? 'required' and jsonb_typeof(it -> 'required') not in ('boolean', 'null') then
        perform private.erp_invalid('bad_item', v_fid); end if;
      if coalesce((it ->> 'required')::boolean, false)
         and (v_f.type in ('lookup', 'rollup', 'auto_number', 'formula') or coalesce(v_f.config ->> 'assign', 'false') = 'true') then
        perform private.erp_invalid('bad_item', v_fid); end if;
      v_n := v_n || jsonb_build_object('required', coalesce((it ->> 'required')::boolean, false));
    elsif v_t = 'heading' then
      if jsonb_typeof(it -> 'id') is distinct from 'string' or (it ->> 'id') !~ '^[A-Za-z0-9_-]{1,40}$'
         or (it ->> 'id') = any(v_hseen) then perform private.erp_invalid('bad_item'); end if;
      v_id := it ->> 'id';
      v_hseen := v_hseen || v_id;
      if jsonb_typeof(it -> 'text_fa') is distinct from 'string' then perform private.erp_invalid('bad_item'); end if;
      v_s := btrim(it ->> 'text_fa');
      if char_length(v_s) not between 1 and 80 then perform private.erp_invalid('bad_item'); end if;
      v_n := jsonb_build_object('t', 'heading', 'id', v_id, 'text_fa', v_s);
      if it ? 'text_en' and jsonb_typeof(it -> 'text_en') <> 'null' then
        if jsonb_typeof(it -> 'text_en') <> 'string' then perform private.erp_invalid('bad_item'); end if;
        v_s := btrim(it ->> 'text_en');
        if char_length(v_s) > 80 then perform private.erp_invalid('bad_item'); end if;
        if v_s <> '' then v_n := v_n || jsonb_build_object('text_en', v_s); end if;
      end if;
    else
      perform private.erp_invalid('bad_item');
    end if;
    v_out := v_out || jsonb_build_array(v_n);
  end loop;
  return v_out;
end; $function$

;

-- ---------------------------------------------------------------- erp_form_missing
CREATE OR REPLACE FUNCTION private.erp_form_missing(p_form public.erp_forms, p_row uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select array_agg(t.e ->> 'field_id' order by t.o)
    from jsonb_array_elements(p_form.items) with ordinality t(e, o)
    join public.erp_fields f on f.id = (t.e ->> 'field_id')::uuid and f.table_id = p_form.table_id
    join public.erp_rows r on r.id = p_row
   where t.e ->> 't' = 'field'
     and coalesce((t.e ->> 'required')::boolean, false)
     and f.active
     and f.type not in ('lookup', 'rollup', 'auto_number', 'formula')
     and coalesce(f.config ->> 'assign', '') <> 'true'
     and case when f.type = 'link' then cardinality(private.erp_link_side(f, p_row)) = 0
              else not (r.cells ? (f.id)::text) end;
$function$

;

-- ---------------------------------------------------------------- app_erp_save_field
CREATE OR REPLACE FUNCTION public.app_erp_save_field(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
          'multi_select','checkbox','person','auto_number','link','lookup','rollup','formula') then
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
end; $function$

;

-- ---------------------------------------------------------------- app_erp_retire_field
CREATE OR REPLACE FUNCTION public.app_erp_retire_field(p_id uuid, p_active boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
                  and (private.erp_name_key(f.name_fa) in (private.erp_name_key(v_f.name_fa), nullif(private.erp_name_key(v_f.name_en), ''))
                       or private.erp_name_key(f.name_en) in (private.erp_name_key(v_f.name_fa), nullif(private.erp_name_key(v_f.name_en), '')))) then
        perform private.erp_invalid('name_taken', p_id); end if;
      if exists (select 1 from public.erp_fields f where f.table_id = v_other and f.active and f.id <> v_rid
                  and (private.erp_name_key(f.name_fa) in (private.erp_name_key(v_r.name_fa), nullif(private.erp_name_key(v_r.name_en), ''))
                       or private.erp_name_key(f.name_en) in (private.erp_name_key(v_r.name_fa), nullif(private.erp_name_key(v_r.name_en), '')))) then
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
      select array_agg(m.name_fa order by m.position, m.id) into v_names from public.erp_fields m
       where m.table_id = v_table and m.type = 'money' and m.active and m.config->>'currency_field_id' = p_id::text;
      -- a money formula counts its currency field too
      v_names := coalesce(v_names, '{}'::text[]) || coalesce((select array_agg(m.name_fa order by m.position, m.id)
        from public.erp_fields m where m.table_id = v_table and m.type = 'formula' and m.active
         and m.config->>'currency_field_id' = p_id::text), '{}'::text[]);
      if cardinality(v_names) = 0 then v_names := null; end if;
      if v_names is not null then perform private.erp_invalid('currency_in_use', p_id, array_length(v_names, 1), v_names); end if;
    end if;
    v_names := private.erp_field_users(array[p_id]);
    if v_names is not null then perform private.erp_invalid('in_use', p_id, array_length(v_names, 1), v_names); end if;
  else
    if exists (select 1 from public.erp_fields f where f.table_id = v_table and f.active and f.id <> p_id
                and (private.erp_name_key(f.name_fa) in (private.erp_name_key(v_f.name_fa), nullif(private.erp_name_key(v_f.name_en), ''))
                     or private.erp_name_key(f.name_en) in (private.erp_name_key(v_f.name_fa), nullif(private.erp_name_key(v_f.name_en), '')))) then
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
end; $function$

;

-- ---------------------------------------------------------------- app_erp_change_type
CREATE OR REPLACE FUNCTION public.app_erp_change_type(p_field uuid, p_type text, p_config jsonb, p_dry_run boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_co uuid := private.erp_company(); v_f public.erp_fields; v_tbl public.erp_tables; v_ok boolean; v_cfg jsonb;
  v_in jsonb; v_dec int := 0; v_map jsonb := '{}'; v_opts jsonb := '[]'; v_n int := 0; v_s text; v_k text;
  r record; v_new jsonb; v_good int := 0; v_bad int := 0; v_fail jsonb := '[]'; v_changes jsonb := '[]'; e jsonb;
  v_ver int; v_rv int; v_fid text; v_names text[];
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
    -- links, lookups and rollups never change type, to or from (C5); a field a lookup / rollup reads keeps its type
    if v_f.type in ('link', 'lookup', 'rollup', 'formula') or p_type in ('link', 'lookup', 'rollup', 'formula') then
      perform private.erp_invalid('type_unsupported', p_field); end if;
    v_names := private.erp_field_users(array[p_field]);
    if v_names is not null then perform private.erp_invalid('in_use', p_field, array_length(v_names, 1), v_names); end if;
    if p_type is null or p_type not in ('text','long_text','number','money','currency','date','single_select',
        'multi_select','checkbox','person','auto_number') then perform private.erp_invalid('bad_value', p_field); end if;
    if p_config is not null and jsonb_typeof(p_config) not in ('object', 'null') then
      perform private.erp_invalid('bad_value', p_field); end if;
    v_in := case when jsonb_typeof(p_config) = 'object' then p_config end;
    v_fid := p_field::text;

    v_ok := case
      when v_f.type in ('currency', 'auto_number') or p_type in ('currency', 'auto_number') then false
      when p_type = v_f.type then false
      when p_type = 'text' then true
      when p_type in ('long_text', 'date') then v_f.type = 'text'
      when p_type = 'number' then v_f.type in ('text', 'money')
      when p_type = 'money' then v_f.type = 'number'
      when p_type = 'single_select' then v_f.type in ('text', 'multi_select')
      when p_type = 'multi_select' then v_f.type = 'single_select'
      else false end;
    if not v_ok then perform private.erp_invalid('type_unsupported', p_field); end if;
    if v_tbl.primary_field_id = p_field and p_type not in ('text', 'number', 'date') then
      perform private.erp_invalid('primary_type', p_field); end if;

    -- the new config
    if p_type in ('single_select', 'multi_select') and v_f.type in ('single_select', 'multi_select') then
      v_cfg := v_f.config;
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
    else
      v_cfg := private.erp_field_config(p_type, null, null, v_tbl.id, p_field);
    end if;
    if p_type = 'number' then v_dec := coalesce((v_cfg ->> 'decimals')::int, 0); end if;

    -- convert (rows locked in id order, after the table row)
    perform 1 from (select x.id from public.erp_rows x where x.table_id = v_tbl.id and x.deleted_at is null
                     order by x.id for update) l;
    for r in select x.id, x.cells -> v_fid as cell from public.erp_rows x
              where x.table_id = v_tbl.id and x.deleted_at is null and x.cells ? v_fid
              order by x.created_at, x.id loop
      v_new := private.erp_convert_cell(v_f.type, p_type, r.cell, v_f.config, v_dec, v_map);
      if v_new = 'null'::jsonb then
        v_bad := v_bad + 1;
        if v_bad <= 50 then v_fail := v_fail || jsonb_build_array(jsonb_build_object('row_id', r.id, 'value', r.cell)); end if;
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
      update public.erp_rows set cells = cells || jsonb_build_object(v_fid, e -> 'n'), version = version + 1,
        updated_at = now(), updated_by = auth.uid() where id = (e ->> 'id')::uuid returning version into v_rv;
      perform private.erp_log('row', (e ->> 'id')::uuid, v_tbl.id, (e ->> 'id')::uuid, p_field, 'update', v_rv,
        e -> 'o', e -> 'n', null);
    end loop;
    return private.erp_field_json(p_field);
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $function$

;
