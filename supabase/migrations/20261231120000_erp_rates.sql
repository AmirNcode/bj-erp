-- ERP exchange rates (FR-107 part A). Spec: docs/specs/2026-12-31-erp-rates-form-rules-view-names-design.md §4.
--
-- A currency is Manual (typed, as before), Market (the free-market dollar, read from Nobitex and Wallex) or a
-- Percent of another currency. Market and percent rates are written into `general_rate`, the one rate every
-- reader already uses. The database reads the exchanges itself with pg_net, from the pg_cron job `bj-erp-fx`.
-- Adds only: a save without the new keys keeps the source, so the app version still running keeps working.

create extension if not exists pg_net;

alter table public.erp_currencies
  add column rate_source text not null default 'manual',
  add column rate_base_id uuid references public.erp_currencies(id),
  add column rate_percent numeric,
  add constraint erp_currencies_rate_source_check check (
    case rate_source
      when 'manual' then rate_base_id is null and rate_percent is null
      when 'market' then rate_base_id is null and rate_percent is null and iso_code = 'USD'
      when 'percent' then rate_base_id is not null and rate_base_id <> id and rate_percent is not null
        and rate_percent > -100 and rate_percent <= 1000 and rate_percent = round(rate_percent, 4)
      else false end);
create index erp_currencies_rate_base_idx on public.erp_currencies (rate_base_id) where rate_base_id is not null;

-- One row: the last accepted reading, the last attempt, and the request in flight. No client grants.
create table private.erp_fx (
  id boolean primary key default true check (id),
  rial numeric, ok_at timestamptz,
  nobitex numeric, wallex numeric, tried_at timestamptz, reason text,
  req_nobitex bigint, req_wallex bigint, req_at timestamptz,
  due boolean not null default false,
  constraint erp_fx_reason_check check (reason in ('no_source', 'needs_both', 'disagree', 'jump', 'error'))
);
insert into private.erp_fx (id) values (true);
alter table private.erp_fx enable row level security;
revoke all on table private.erp_fx from public, anon, authenticated;

-- ── percent rows ─────────────────────────────────────────────────────────────

-- Whole Rials from 100 up, else 4 decimals. Does not check the range (see erp_rate_fits).
create function private.erp_rate_from(p_base numeric, p_percent numeric) returns numeric
  language sql immutable set search_path to '' as $$
  select case when x.r >= 100 then round(x.r) else round(x.r, 4) end
    from (select p_base * (100 + p_percent) / 100 as r) x;
$$;

-- The range of erp_currencies.general_rate.
create function private.erp_rate_fits(p_rate numeric) returns boolean
  language sql immutable set search_path to '' as $$
  select p_rate is null or (p_rate > 0 and p_rate < 1e15);
$$;

-- One transaction-wide lock for everything that writes rates, taken before any currency row.
create function private.erp_fx_lock() returns void
  language sql set search_path to '' as $$
  select pg_advisory_xact_lock(hashtextextended('bj-erp-fx', 0));
$$;

-- A history line written without a session (the job has none), so company and actor are given.
create function private.erp_currency_log(p_company uuid, p_actor uuid, p_id uuid, p_old jsonb) returns void
  language sql security definer set search_path to '' as $$
  insert into public.erp_changes (id, company_id, actor, entity, entity_id, op, old, new)
  values (gen_random_uuid(), p_company, p_actor, 'currency', p_id, 'update', p_old, private.erp_currency_json(p_id));
$$;

-- Recomputes the active percent rows of a base. By hand (p_actor set) a rate that does not fit refuses the
-- save; from the market it leaves that row without a rate, so the others still update.
create function private.erp_rates_follow(p_base uuid, p_actor uuid) returns void
  language plpgsql security definer set search_path to '' as $$
declare v_base numeric; v_rate numeric; v_oldj jsonb; r public.erp_currencies;
begin
  select c.general_rate into v_base from public.erp_currencies c where c.id = p_base;
  for r in select * from public.erp_currencies c
            where c.rate_base_id = p_base and c.rate_source = 'percent' and c.active order by c.id for update loop
    v_rate := private.erp_rate_from(v_base, r.rate_percent);
    if not private.erp_rate_fits(v_rate) then
      if p_actor is not null then perform private.erp_invalid('rate_range', null, 1, array[r.name_fa]); end if;
      v_rate := null;
    end if;
    continue when v_rate is not distinct from r.general_rate;
    v_oldj := private.erp_currency_json(r.id);
    update public.erp_currencies set general_rate = v_rate, rate_updated_at = now(), rate_updated_by = null where id = r.id;
    perform private.erp_currency_log(r.company_id, p_actor, r.id, v_oldj);
  end loop;
end $$;

-- ── reading the market ───────────────────────────────────────────────────────

-- Nobitex: last Tether trade, already Rial. Anything unreadable gives null; never raises.
create function private.erp_fx_nobitex(p_body text) returns numeric
  language plpgsql immutable set search_path to '' as $$
declare v jsonb; r numeric;
begin
  v := p_body::jsonb #> '{stats,usdt-rls}';
  if v ->> 'isClosed' = 'true' then return null; end if;
  r := round((v ->> 'latest')::numeric);
  return case when r > 0 and r < 1e15 then r end;
exception when others then return null;
end $$;

-- Wallex: median of the latest Tether trades, Toman to Rial. Never raises.
create function private.erp_fx_wallex(p_body text) returns numeric
  language plpgsql immutable set search_path to '' as $$
declare a numeric[]; n int; r numeric;
begin
  select array_agg(x.price order by x.price) into a from (
    select case when t ->> 'price' ~ '^[0-9]{1,15}(\.[0-9]{1,20})?$' then (t ->> 'price')::numeric end as price
      from jsonb_array_elements(p_body::jsonb #> '{result,latestTrades}') t
     where t ->> 'symbol' = 'USDTTMN') x where x.price > 0;
  n := cardinality(a);
  if coalesce(n, 0) = 0 then return null; end if;
  r := round((a[(n + 1) / 2] + a[n / 2 + 1]) / 2 * 10);
  return case when r > 0 and r < 1e15 then r end;
exception when others then return null;
end $$;

-- Whether two answers are believable: {rial} or {reason}. No clock, no network (§4.3).
create function private.erp_fx_combine(p_nobitex numeric, p_wallex numeric, p_previous numeric) returns jsonb
  language plpgsql immutable set search_path to '' as $$
declare v numeric; v_limit numeric := 10;
begin
  if p_nobitex is null and p_wallex is null then return '{"reason":"no_source"}'; end if;
  if p_nobitex is not null and p_wallex is not null then
    if abs(p_nobitex - p_wallex) * 100 <= 2 * least(p_nobitex, p_wallex) then
      v := round((p_nobitex + p_wallex) / 2); v_limit := 25;
    elsif p_previous is null then return '{"reason":"disagree"}';
    else v := case when abs(p_wallex - p_previous) < abs(p_nobitex - p_previous) then p_wallex else p_nobitex end;
    end if;
  elsif p_previous is null then return '{"reason":"needs_both"}';
  else v := coalesce(p_nobitex, p_wallex);
  end if;
  if p_previous is not null and abs(v - p_previous) * 100 > v_limit * p_previous then return '{"reason":"jump"}'; end if;
  return jsonb_build_object('rial', v);
end $$;

-- Writes an accepted reading into every active Market row of every company, then their percent rows.
create function private.erp_fx_publish(p_rial numeric) returns void
  language plpgsql security definer set search_path to '' as $$
declare r public.erp_currencies; v_oldj jsonb;
begin
  for r in select * from public.erp_currencies c where c.rate_source = 'market' and c.active order by c.id for update loop
    v_oldj := private.erp_currency_json(r.id);
    update public.erp_currencies set general_rate = p_rial, rate_updated_at = now(), rate_updated_by = null where id = r.id;
    if r.general_rate is distinct from p_rial then
      perform private.erp_currency_log(r.company_id, null, r.id, v_oldj);
      perform private.erp_rates_follow(r.id, null);
    end if;
  end loop;
end $$;

-- One finished attempt: parse both answers (null = none), judge, store, publish. All of a reading but pg_net.
create function private.erp_fx_store(p_nobitex text, p_wallex text) returns void
  language plpgsql security definer set search_path to '' as $$
declare
  x private.erp_fx; v jsonb;
  v_n numeric := private.erp_fx_nobitex(p_nobitex); v_w numeric := private.erp_fx_wallex(p_wallex);
begin
  select * into x from private.erp_fx for update;
  v := private.erp_fx_combine(v_n, v_w, case when x.ok_at >= now() - interval '7 days' then x.rial end);
  update private.erp_fx set nobitex = v_n, wallex = v_w, tried_at = now(), reason = v ->> 'reason' where id;
  if v ? 'rial' then
    update private.erp_fx set rial = (v ->> 'rial')::numeric, ok_at = now(), due = false where id;
    perform private.erp_fx_publish((v ->> 'rial')::numeric);
  end if;
end $$;

-- ── the job ──────────────────────────────────────────────────────────────────

create function private.erp_fx_job() returns boolean
  language plpgsql stable security definer set search_path to '' as $$
declare v boolean;
begin
  if to_regclass('cron.job') is null then return false; end if;
  execute $q$select exists (select 1 from cron.job where jobname = 'bj-erp-fx' and active)$q$ into v;
  return v;
end $$;

-- Queues both requests (pg_net sends them after commit). The caller holds the lock.
create function private.erp_fx_send() returns void
  language plpgsql security definer set search_path to '' as $$
declare a bigint; b bigint;
begin
  update private.erp_fx set due = false where id;
  begin
    a := net.http_get('https://apiv2.nobitex.ir/market/stats?srcCurrency=usdt&dstCurrency=rls', timeout_milliseconds := 15000);
    b := net.http_get('https://api.wallex.ir/v1/trades?symbol=USDTTMN', timeout_milliseconds := 15000);
    update private.erp_fx set req_nobitex = a, req_wallex = b, req_at = now() where id;
  exception when others then
    -- Undoes the queued request too. The next try is 30 minutes later.
    update private.erp_fx set req_nobitex = null, req_wallex = null, req_at = null,
      nobitex = null, wallex = null, tried_at = now(), reason = 'error' where id;
  end;
end $$;

-- Every 30 seconds: read finished replies, then ask when a reading is due (§4.4).
create function private.erp_fx_tick() returns void
  language plpgsql security definer set search_path to '' as $$
declare x private.erp_fx; a record; b record; v_slot timestamptz;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('bj-erp-fx', 0)) then return; end if;
  select * into x from private.erp_fx;
  if x.req_at is not null then
    select r.id, case when r.status_code between 200 and 299 and not coalesce(r.timed_out, false) then r.content end as body
      into a from net._http_response r where r.id = x.req_nobitex;
    select r.id, case when r.status_code between 200 and 299 and not coalesce(r.timed_out, false) then r.content end as body
      into b from net._http_response r where r.id = x.req_wallex;
    if (a.id is null or b.id is null) and x.req_at > now() - interval '2 minutes' then return; end if;
    -- Outside the block below, so a reading that fails is over: it can neither repeat nor stay in flight.
    update private.erp_fx set req_nobitex = null, req_wallex = null, req_at = null, tried_at = now() where id;
    begin
      perform private.erp_fx_store(a.body, b.body);
    exception when others then
      update private.erp_fx set nobitex = null, wallex = null, reason = 'error' where id;
    end;
    select * into x from private.erp_fx;
  end if;
  if not exists (select 1 from public.erp_currencies c where c.rate_source = 'market' and c.active) then return; end if;
  -- 17:30 UTC = 21:00 Tehran (Iran has no summer time).
  v_slot := (date_trunc('day', now() at time zone 'utc') + interval '17 hours 30 minutes') at time zone 'utc';
  if v_slot > now() then v_slot := v_slot - interval '1 day'; end if;
  if x.due or ((x.ok_at is null or x.ok_at < v_slot)
               and (x.tried_at is null or x.tried_at <= now() - interval '30 minutes')) then
    perform private.erp_fx_send();
  end if;
end $$;

-- ── what the app calls ───────────────────────────────────────────────────────

create or replace function private.erp_currency_json(p_id uuid) returns jsonb
  language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('id', c.id, 'iso_code', c.iso_code, 'name_fa', c.name_fa, 'name_en', c.name_en,
    'symbol', c.symbol, 'decimals', c.decimals, 'general_rate', trim_scale(c.general_rate)::text,
    'rate_updated_at', c.rate_updated_at, 'rate_updated_by_name', pr.full_name, 'active', c.active,
    'position', c.position, 'used', private.erp_currency_used(c.id),
    'rate_source', c.rate_source, 'rate_base_id', c.rate_base_id, 'rate_percent', trim_scale(c.rate_percent)::text,
    -- Market, but not showing the last accepted reading: the switch came when none was fresh enough.
    'rate_waiting', c.rate_source = 'market' and c.active
      and (c.general_rate is null or c.general_rate is distinct from (select x.rial from private.erp_fx x)))
    from public.erp_currencies c left join public.profiles pr on pr.id = c.rate_updated_by
   where c.id = p_id;
$$;

-- A percent row's base: active, same company, not a percent row itself.
create function private.erp_rate_base_check(p_company uuid, p_id uuid, p_base uuid) returns void
  language plpgsql stable security definer set search_path to '' as $$
begin
  if p_base = p_id or not exists (select 1 from public.erp_currencies b
      where b.id = p_base and b.company_id = p_company and b.active and b.rate_source <> 'percent') then
    perform private.erp_invalid('rate_base'); end if;
end $$;

-- Refuses when active percent rows follow this one.
create function private.erp_rate_followed_check(p_id uuid) returns void
  language plpgsql stable security definer set search_path to '' as $$
declare v text[];
begin
  select array_agg(c.name_fa order by c.position, c.id) into v from public.erp_currencies c
   where c.rate_base_id = p_id and c.rate_source = 'percent' and c.active;
  if v is not null then perform private.erp_invalid('rate_followed', null, cardinality(v), v); end if;
end $$;

create or replace function public.app_erp_save_currency(p jsonb) returns jsonb
  language plpgsql security definer set search_path to '' as $_$
declare
  v_co uuid := private.erp_company(); v_op uuid; v_res jsonb; v_id uuid; v_old public.erp_currencies; v_exists boolean;
  v_iso text; v_fa text; v_en text; v_sym text; v_dec int; v_rate numeric; v_pos int; v_oldj jsonb; v_new jsonb;
  v_src text; v_base uuid; v_pct numeric; v_active boolean; v_at timestamptz; v_by uuid; v_fx private.erp_fx;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  perform private.erp_fx_lock();
  if jsonb_typeof(p) is distinct from 'object' then perform private.erp_invalid('bad_value'); end if;
  begin
    v_op := nullif(p->>'client_op', '')::uuid;
    v_res := private.erp_op_get(v_op);
    if v_res is not null then return v_res; end if;
    v_id := coalesce(nullif(p->>'id', '')::uuid, gen_random_uuid());
    select * into v_old from public.erp_currencies where id = v_id for update;
    v_exists := found;
    if v_exists and v_old.company_id <> v_co then raise exception 'erp: forbidden' using errcode = '42501'; end if;
    v_active := not v_exists or v_old.active;
    v_iso := case when p ? 'iso_code' then p->>'iso_code' else v_old.iso_code end;
    if v_iso is null or v_iso !~ '^[A-Z]{3}$' then perform private.erp_invalid('bad_value'); end if;
    if v_exists and v_iso <> v_old.iso_code and private.erp_currency_used(v_id) then
      perform private.erp_invalid('iso_locked'); end if;
    v_fa := case when p ? 'name_fa' then btrim(coalesce(p->>'name_fa', '')) else coalesce(v_old.name_fa, '') end;
    v_en := case when p ? 'name_en' then nullif(btrim(coalesce(p->>'name_en', '')), '') else v_old.name_en end;
    v_sym := case when p ? 'symbol' then nullif(btrim(coalesce(p->>'symbol', '')), '') else v_old.symbol end;
    if char_length(v_fa) = 0 then perform private.erp_invalid('name_required'); end if;
    if char_length(v_fa) > 80 or char_length(coalesce(v_en, '')) > 80 or char_length(coalesce(v_sym, '')) > 10 then
      perform private.erp_invalid('too_long'); end if;
    if p ? 'decimals' and jsonb_typeof(p->'decimals') is distinct from 'number' then perform private.erp_invalid('bad_value'); end if;
    if not (p ? 'decimals') and not v_exists then perform private.erp_invalid('bad_value'); end if;
    if p ? 'decimals' then
      if (p->>'decimals')::numeric <> trunc((p->>'decimals')::numeric) then perform private.erp_invalid('bad_value'); end if;
      v_dec := (p->>'decimals')::int;
    else v_dec := v_old.decimals; end if;
    if v_dec not between 0 and 4 then perform private.erp_invalid('bad_value'); end if;

    -- Where the rate comes from. Absent keys keep their value, so the previous app version cannot change it.
    v_src := case when p ? 'rate_source' then p->>'rate_source' else coalesce(v_old.rate_source, 'manual') end;
    if v_src is null or v_src not in ('manual', 'market', 'percent') then perform private.erp_invalid('bad_value'); end if;
    if v_src = 'market' and v_iso <> 'USD' then perform private.erp_invalid('rate_market_usd'); end if;
    if v_src = 'percent' then
      v_base := case when p ? 'rate_base_id' then nullif(p->>'rate_base_id', '')::uuid else v_old.rate_base_id end;
      v_pct := case when p ? 'rate_percent' then nullif(btrim(coalesce(p->>'rate_percent', '')), '')::numeric else v_old.rate_percent end;
      if v_base is null then perform private.erp_invalid('rate_base'); end if;
      if v_pct is null or not (v_pct > -100 and v_pct <= 1000) or v_pct <> round(v_pct, 4) then
        perform private.erp_invalid('bad_value'); end if;
      if not v_exists or v_old.rate_source <> 'percent' or v_base <> v_old.rate_base_id or v_pct <> v_old.rate_percent then
        perform private.erp_rate_base_check(v_co, v_id, v_base); end if;
      if v_exists and v_old.rate_source <> 'percent' then perform private.erp_rate_followed_check(v_id); end if;
    end if;

    -- The rate, its time and its author. A typed rate counts only for a Manual row.
    v_rate := v_old.general_rate; v_at := v_old.rate_updated_at; v_by := v_old.rate_updated_by;
    if v_src = 'manual' then
      if p ? 'general_rate' then v_rate := nullif(btrim(coalesce(p->>'general_rate', '')), '')::numeric; end if;
      if v_rate is not null and not (v_rate > 0 and v_rate < 1e15) then perform private.erp_invalid('bad_value'); end if;
      if v_rate is distinct from v_old.general_rate then v_at := now(); v_by := auth.uid(); end if;
    elsif v_src = 'percent' and v_active then
      v_rate := private.erp_rate_from((select b.general_rate from public.erp_currencies b where b.id = v_base), v_pct);
      if not private.erp_rate_fits(v_rate) then perform private.erp_invalid('rate_range', null, 1, array[v_fa]); end if;
      if v_rate is distinct from v_old.general_rate then v_at := now(); end if;
      v_by := null;
    elsif v_src = 'market' and v_active and v_old.rate_source is distinct from 'market' then
      select * into v_fx from private.erp_fx;
      if v_fx.ok_at >= now() - interval '36 hours' then
        v_rate := v_fx.rial; v_at := now(); v_by := null;
      else
        -- Keep the old rate and its author; the row shows that it waits. Ask on the next run.
        update private.erp_fx set due = true where id;
      end if;
    end if;

    v_pos := case when nullif(p->>'position', '') is not null then (p->>'position')::int
                  when v_exists then v_old.position
                  else (select coalesce(max(position), -1) + 1 from public.erp_currencies where company_id = v_co) end;
    if v_exists then
      v_oldj := private.erp_currency_json(v_id);
      update public.erp_currencies set iso_code = v_iso, name_fa = v_fa, name_en = v_en, symbol = v_sym,
        decimals = v_dec, general_rate = v_rate, position = v_pos,
        rate_source = v_src, rate_base_id = v_base, rate_percent = v_pct,
        rate_updated_at = v_at, rate_updated_by = v_by,
        updated_at = now(), updated_by = auth.uid() where id = v_id;
      if v_rate is distinct from v_old.general_rate then perform private.erp_rates_follow(v_id, auth.uid()); end if;
    else
      insert into public.erp_currencies(id, company_id, iso_code, name_fa, name_en, symbol, decimals, general_rate,
          rate_source, rate_base_id, rate_percent, rate_updated_at, rate_updated_by, position, created_by, updated_by)
        values (v_id, v_co, v_iso, v_fa, v_en, v_sym, v_dec, v_rate, v_src, v_base, v_pct, v_at, v_by,
          v_pos, auth.uid(), auth.uid());
    end if;
    v_new := private.erp_currency_json(v_id);
    if v_new is distinct from v_oldj then
      perform private.erp_log('currency', v_id, null, null, null, case when v_exists then 'update' else 'create' end,
        null, v_oldj, v_new, v_op);
    end if;
    perform private.erp_op_put(v_op, 'save_currency', v_new);
    return v_new;
  exception when check_violation or not_null_violation or foreign_key_violation or unique_violation
      or invalid_text_representation or string_data_right_truncation or numeric_value_out_of_range then
    perform private.erp_invalid('bad_value');
  end;
end; $_$;

create or replace function public.app_erp_retire_currency(p_id uuid, p_active boolean) returns void
  language plpgsql security definer set search_path to '' as $$
declare
  v_co uuid := private.erp_company(); v_c public.erp_currencies; v_oldj jsonb; v_on boolean := coalesce(p_active, false);
  v_rate numeric; v_at timestamptz; v_by uuid; v_fx private.erp_fx;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  perform private.erp_fx_lock();
  select * into v_c from public.erp_currencies where id = p_id and company_id = v_co for update;
  if not found then raise exception 'erp: not found' using errcode = 'P0002'; end if;
  if v_c.active = v_on then return; end if;
  v_rate := v_c.general_rate; v_at := v_c.rate_updated_at; v_by := v_c.rate_updated_by;
  if not v_on then perform private.erp_rate_followed_check(p_id);
  elsif v_c.rate_source = 'percent' then
    perform private.erp_rate_base_check(v_co, p_id, v_c.rate_base_id);
    v_rate := private.erp_rate_from((select b.general_rate from public.erp_currencies b where b.id = v_c.rate_base_id), v_c.rate_percent);
    if not private.erp_rate_fits(v_rate) then perform private.erp_invalid('rate_range', null, 1, array[v_c.name_fa]); end if;
    if v_rate is distinct from v_c.general_rate then v_at := now(); end if;
    v_by := null;
  elsif v_c.rate_source = 'market' then
    select * into v_fx from private.erp_fx;
    if v_fx.ok_at >= now() - interval '36 hours' then v_rate := v_fx.rial; v_at := now(); v_by := null;
    else update private.erp_fx set due = true where id;
    end if;
  end if;
  v_oldj := private.erp_currency_json(p_id);
  update public.erp_currencies set active = v_on, general_rate = v_rate, rate_updated_at = v_at, rate_updated_by = v_by,
    updated_at = now(), updated_by = auth.uid() where id = p_id;
  perform private.erp_log('currency', p_id, null, null, null, case when v_on then 'restore' else 'retire' end,
    null, v_oldj, private.erp_currency_json(p_id), null);
end; $$;

create function public.app_erp_rates() returns jsonb
  language plpgsql stable security definer set search_path to '' as $$
begin
  if not private.erp_reader() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  return (select coalesce(jsonb_object_agg(c.id, trim_scale(c.general_rate)::text), '{}'::jsonb)
            from public.erp_currencies c where c.company_id = private.erp_company());
end $$;

create function public.app_erp_fx_status() returns jsonb
  language plpgsql stable security definer set search_path to '' as $$
begin
  if not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  return (select jsonb_build_object(
      'market', exists (select 1 from public.erp_currencies c
                         where c.company_id = private.erp_company() and c.rate_source = 'market' and c.active),
      'job', private.erp_fx_job(), 'busy', x.req_at is not null or x.due,
      'rial', trim_scale(x.rial)::text, 'ok_at', x.ok_at, 'tried_at', x.tried_at,
      'nobitex', trim_scale(x.nobitex)::text, 'wallex', trim_scale(x.wallex)::text, 'reason', x.reason)
    from private.erp_fx x);
end $$;

create function public.app_erp_fx_refresh() returns jsonb
  language plpgsql security definer set search_path to '' as $$
declare v_co uuid := private.erp_company(); x private.erp_fx;
begin
  if v_co is null or not private.erp_can_build() then raise exception 'erp: forbidden' using errcode = '42501'; end if;
  perform private.erp_fx_lock();
  -- Without the job nothing would collect the replies.
  if not private.erp_fx_job() or not exists (select 1 from public.erp_currencies c
      where c.company_id = v_co and c.rate_source = 'market' and c.active) then
    perform private.erp_invalid('fx_no_job'); end if;
  select * into x from private.erp_fx;
  if x.req_at is not null or x.tried_at > now() - interval '30 seconds' then perform private.erp_invalid('fx_busy'); end if;
  perform private.erp_fx_send();
  return public.app_erp_fx_status();
end $$;

-- ── grants ───────────────────────────────────────────────────────────────────
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('erp_rate_from', 'erp_rate_fits', 'erp_fx_lock', 'erp_currency_log',
              'erp_rates_follow', 'erp_fx_nobitex', 'erp_fx_wallex', 'erp_fx_combine', 'erp_fx_publish', 'erp_fx_store',
              'erp_fx_job', 'erp_fx_send', 'erp_fx_tick', 'erp_rate_base_check', 'erp_rate_followed_check') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $$;
revoke all on function public.app_erp_rates(), public.app_erp_fx_status(), public.app_erp_fx_refresh() from public, anon;
grant execute on function public.app_erp_rates(), public.app_erp_fx_status(), public.app_erp_fx_refresh() to authenticated;

-- ── schedule (pg_cron lives only in the 'postgres' database) ─────────────────
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('bj-erp-fx', '30 seconds', 'select private.erp_fx_tick()');
  end if;
end $$;
