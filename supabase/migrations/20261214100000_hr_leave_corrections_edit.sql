-- FR-103 (2026-12-14): an HR edit of an approved leave may record the uncovered part as unpaid time,
-- and the edit preview shows the split before saving.
--   * request_corrections gets action ('edit' | 'cancel'; cancel is used by the next migration),
--     unpaid_before and unpaid_after.
--   * private.edit_balance_split: the one split rule shared by the save and the preview.
--     An HR edit (editor <> requester) never refuses for balance: what the balance does not cover
--     becomes unpaid time. An edit by the requester keeps today's refusals.
--   * private.edit_request_impl: function body copied from supabase/schema.sql with only the FR-103
--     lines changed (balance block through the helper, unpaid_before/after in the correction row).
--   * public.app_request_edit_preview: stable, writes and locks nothing.

alter table public.request_corrections
  add column action text not null default 'edit',
  add column unpaid_before integer,
  add column unpaid_after integer;
alter table public.request_corrections
  add constraint request_corrections_action_check check (action in ('edit','cancel'));
comment on table public.request_corrections is
  'FR-84/FR-91/FR-103: one row per edit (action edit) or HR cancel (action cancel) of an approved request. Append-only; RPCs only. Rows from before FR-91 are daily trips: unit day, day part full, minutes null. unpaid_before/after: leave only, null before FR-103.';

create function private.edit_balance_split(p_request uuid, p_new_minutes integer, p_hr boolean)
returns table(rule text, paid integer, unpaid integer, balance integer, available integer, error text)
language plpgsql stable security definer
set search_path to ''
as $$
declare
  r public.leave_requests%rowtype;
  lt public.leave_types%rowtype;
  v_rule text;
  v_old_paid integer;
  v_extra integer;
  v_balance integer;
  v_avail integer;
  v_paid integer;
  v_unpaid integer;
  v_error text;
begin
  select * into r from public.leave_requests where id = p_request;
  select * into lt from public.leave_types where id = r.leave_type_id;
  v_old_paid := r.requested_minutes - r.unpaid_minutes;
  v_extra := p_new_minutes - r.requested_minutes;

  if not coalesce(lt.affects_balance, false) then
    -- No balance: a paid type is never unpaid, an unpaid type always is.
    v_unpaid := case when not coalesce(lt.is_paid, false) then p_new_minutes else 0 end;
    return query select 'none'::text, p_new_minutes - v_unpaid, v_unpaid, null::integer, null::integer, null::text;
    return;
  end if;

  v_balance := public.current_leave_balance(r.employee_id, r.leave_type_id);
  v_rule := private.balance_rule(r.employee_id, r.leave_type_id);
  if v_rule = 'strict' then
    v_avail := v_balance - private.pending_leave_minutes(r.employee_id, r.leave_type_id, r.id);
  end if;

  if v_rule = 'overdraft' then
    v_paid := p_new_minutes;
  elsif p_hr then
    if v_extra > 0 then
      v_paid := v_old_paid + least(v_extra,
        greatest(case when v_rule = 'strict' then v_avail else v_balance end, 0));
    else
      v_paid := least(p_new_minutes, v_old_paid);
    end if;
  elsif v_rule = 'strict' then
    -- Own edit. Preserve historical unpaid time on increases. Reductions remove unpaid time first.
    v_paid := least(p_new_minutes, v_old_paid) + greatest(p_new_minutes - r.requested_minutes, 0);
    if v_paid > v_old_paid and v_paid - v_old_paid > v_avail then
      v_error := 'request exceeds available balance';
    end if;
  else
    v_paid := least(p_new_minutes, greatest(v_balance, 0) + v_old_paid);
    if p_new_minutes - v_paid > r.unpaid_minutes then
      v_error := 'an edit cannot make leave unpaid';
    end if;
  end if;

  if v_error is not null then
    return query select v_rule, null::integer, null::integer, v_balance, v_avail, v_error;
  else
    return query select v_rule, v_paid, p_new_minutes - v_paid, v_balance, v_avail, null::text;
  end if;
end $$;
revoke all on function private.edit_balance_split(uuid, integer, boolean) from public, anon, authenticated;

create or replace function private.edit_request_impl(p_uid uuid, p_request uuid, p_unit public.leave_unit, p_start date, p_end date, p_day_part public.day_part, p_start_time time without time zone, p_end_time time without time zone, p_per_diem_rials bigint, p_reason text, p_signature_data text, p_signature_authorized boolean) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_part public.day_part := coalesce(p_day_part, 'full');
  r public.leave_requests%rowtype;
  lt public.leave_types%rowtype;
  v_per_diem bigint;
  v_by_requester boolean;
  v_minutes integer;
  v_unpaid integer;
  v_shape_changed boolean;
  v_dates_changed boolean;
  v_balance integer;
  s record;
  v_old_paid integer;
  v_new_paid integer;
  v_delta integer := 0;
  v_win_start time;
  v_win_end time;
  v_cap integer;
  v_day_used integer;
  v_net integer;
  v_now timestamptz;
  v_id uuid;
begin
  if p_uid is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into r from public.leave_requests where id = p_request;
  if r.id is null then raise exception 'request not found' using errcode = 'P0002'; end if;
  if not private.can_edit_request(p_uid, p_request, p_unit) then
    raise exception 'not allowed to edit this request' using errcode = '42501';
  end if;
  if not coalesce(p_signature_authorized, false) or p_signature_data is null
     or p_signature_data !~ '^data:image/png;base64,[A-Za-z0-9+/]+=*$' then
    raise exception 'signature is required' using errcode = '22023';
  end if;
  if p_per_diem_rials < 0 then raise exception 'per diem must be 0 or more' using errcode = '22023'; end if;
  if v_reason = '' then raise exception 'a reason is required' using errcode = '22023'; end if;
  if char_length(v_reason) > 1000 then raise exception 'reason is too long' using errcode = '22023'; end if;

  -- Lock order: the company's approval lock, then the employee's leave lock.
  perform private.approval_lock(r.company_id);
  perform pg_advisory_xact_lock(hashtextextended('leave:' || r.employee_id::text, 0));
  select * into r from public.leave_requests where id = p_request for update;
  if r.id is null then raise exception 'request not found' using errcode = 'P0002'; end if;
  -- The gate again: roles, activity and the request itself may have changed while waiting.
  if not private.can_edit_request(p_uid, p_request, p_unit) then
    raise exception 'not allowed to edit this request' using errcode = '42501';
  end if;
  if r.status <> 'approved' then
    raise exception 'only an approved request can be edited' using errcode = '22023';
  end if;
  if r.kind = 'errand'
     and exists (select 1 from public.errand_extensions e where e.request_id = r.id and e.status = 'pending') then
    raise exception 'an extension is waiting for HR' using errcode = '22023';
  end if;

  -- Shape of the target.
  if p_unit is null or p_start is null or p_end is null then
    raise exception 'start and end dates are required' using errcode = '22023';
  end if;
  if p_end < p_start then
    raise exception 'start date must not be after end date' using errcode = '22023';
  end if;
  if p_end - p_start > 366 then
    raise exception 'date range too long' using errcode = '22023';
  end if;
  if p_unit = 'hour' then
    if p_start <> p_end or p_start_time is null or p_end_time is null or p_end_time <= p_start_time then
      raise exception 'end time must be after start time' using errcode = '22023';
    end if;
    if v_part <> 'full' then raise exception 'invalid request shape' using errcode = '22023'; end if;
  else
    if p_start_time is not null or p_end_time is not null
       or (r.kind = 'errand' and v_part <> 'full') then
      raise exception 'invalid request shape' using errcode = '22023';
    end if;
  end if;

  -- Per diem: only on a daily errand. null keeps it; a trip turned hourly loses it (FR-61).
  if r.kind = 'errand' and p_unit = 'day' then
    v_per_diem := coalesce(p_per_diem_rials, r.per_diem_rials);
  else
    v_per_diem := null;
  end if;
  v_by_requester := case when v_per_diem is distinct from r.per_diem_rials then false
                         else r.per_diem_by_requester end;

  if (p_unit, p_start, p_end, v_part, p_start_time, p_end_time, v_per_diem)
     is not distinct from (r.unit, r.start_date, r.end_date, r.day_part, r.start_time, r.end_time, r.per_diem_rials) then
    raise exception 'nothing to edit' using errcode = '22023';
  end if;
  v_shape_changed := (p_unit, p_start, p_end, v_part, p_start_time, p_end_time)
    is distinct from (r.unit, r.start_date, r.end_date, r.day_part, r.start_time, r.end_time);
  v_dates_changed := (p_start, p_end) is distinct from (r.start_date, r.end_date);

  v_minutes := r.requested_minutes;
  v_unpaid := r.unpaid_minutes;

  if v_shape_changed then
    if r.kind = 'errand' and r.unit = 'day' and p_unit = 'hour'
       and exists (select 1 from public.errand_extensions e where e.request_id = r.id and e.status = 'approved') then
      raise exception 'an extended trip cannot become an hourly errand' using errcode = '22023';
    end if;

    -- A trip becomes an hourly errand only while procurement has not started on it.
    if r.kind = 'errand' and r.unit = 'day' and p_unit = 'hour'
       and exists (select 1 from public.travel_bookings b
                    where b.request_id = r.id and (b.first_saved_at is not null or b.done_at is not null)) then
      raise exception 'procurement has started booking this trip' using errcode = '22023';
    end if;

    if r.kind = 'leave' then
      select * into lt from public.leave_types where id = r.leave_type_id;
    end if;

    -- Hourly leave: the rules of a new hourly request, the request itself excluded.
    if r.kind = 'leave' and p_unit = 'hour' then
      if r.unit = 'day' and not coalesce(lt.allow_hourly, false) then
        raise exception 'this leave type cannot be taken hourly' using errcode = '22023';
      end if;
      select work_start, work_end, max_hourly_minutes_per_day
        into v_win_start, v_win_end, v_cap
        from public.work_settings where company_id = r.company_id limit 1;
      v_win_start := coalesce(v_win_start, '07:00'::time);
      v_win_end := coalesce(v_win_end, '15:00'::time);
      v_cap := coalesce(v_cap, 240);
      if p_start_time < v_win_start or p_end_time > v_win_end then
        raise exception 'times must fall within working hours' using errcode = '22023';
      end if;
      -- FR-93: the cap counts net minutes (lunch break excluded).
      v_net := (extract(epoch from (p_end_time - p_start_time)) / 60)::int
               - private.lunch_overlap_minutes(r.company_id, p_start_time, p_end_time);
      if v_net > v_cap then
        raise exception 'hourly leave exceeds the daily limit' using errcode = '22023';
      end if;
      -- FR-93: a lunch-only (0-minute) request neither takes nor is blocked by the slot.
      if v_net > 0 and exists (
        select 1 from public.leave_requests x
         where x.employee_id = r.employee_id and x.id <> r.id
           and x.kind = 'leave' and x.unit = 'hour' and x.start_date = p_start
           and x.status in ('pending', 'approved')
           and x.requested_minutes > 0
      ) then
        raise exception 'only one hourly leave per day' using errcode = '22023';
      end if;
      select coalesce(sum(x.requested_minutes), 0) into v_day_used
        from public.leave_requests x
       where x.employee_id = r.employee_id and x.id <> r.id
         and x.kind = 'leave' and x.unit = 'hour' and x.start_date = p_start
         and x.status in ('pending', 'approved');
      if v_day_used + v_net > v_cap then
        raise exception 'hourly leave exceeds the daily limit' using errcode = '22023';
      end if;
    end if;

    -- No overlap with the person's other requests (the request's own old range does not count).
    if exists (
      select 1 from public.leave_requests x
       where x.employee_id = r.employee_id and x.id <> r.id
         and x.status in ('pending', 'approved')
         and x.start_date <= p_end and x.end_date >= p_start
         and not (x.kind = 'leave' and x.unit = 'hour' and r.kind = 'errand')
         and not (r.kind = 'leave' and p_unit = 'hour' and x.kind = 'errand')
         and (x.unit = 'day' or p_unit = 'day'
              or (x.start_time < p_end_time and x.end_time > p_start_time))
    ) or (r.kind = 'errand' and p_unit = 'day'
          and private.extension_overlaps(r.id, r.employee_id, p_start, p_end)) then
      raise exception 'overlapping leave request exists' using errcode = '22023';
    end if;

    v_minutes := public.compute_requested_minutes(
      r.company_id, p_start, p_end, v_part, p_unit, p_start_time, p_end_time, r.kind);
    if v_minutes <= 0
       -- FR-93: a lunch-only hourly leave on a working day deducts 0 and stays valid.
       and not (r.kind = 'leave' and p_unit = 'hour'
                and p_end_time > p_start_time
                and private.is_working_day(r.company_id, p_start)) then
      raise exception 'requested days must be greater than 0 (all days fall on weekend/holiday or dates invalid)'
        using errcode = '22023';
    end if;

    -- Balance (FR-103). The requester's own edit may not create or grow an unpaid part; an HR edit
    -- records what the balance does not cover as unpaid time. One rule, shared with the preview.
    if r.kind = 'leave' then
      select * into s from private.edit_balance_split(r.id, v_minutes, p_uid <> r.employee_id);
      if s.error is not null then
        raise exception using message = s.error, errcode = '22023';
      end if;
      v_unpaid := s.unpaid;
      v_balance := s.balance;
      if s.rule <> 'none' then
        v_old_paid := r.requested_minutes - r.unpaid_minutes;
        v_new_paid := s.paid;
        v_delta := v_old_paid - v_new_paid;   -- > 0 returns time, < 0 takes it
      end if;
    else
      v_unpaid := 0;
    end if;
  end if;

  v_now := clock_timestamp();
  insert into public.request_corrections (
    request_id, company_id, old_start_date, new_start_date, old_end_date, new_end_date,
    per_diem_before, per_diem_after, reason, corrected_by, corrected_at,
    signature_data, signature_consent_at,
    old_unit, new_unit, old_day_part, new_day_part,
    old_start_time, new_start_time, old_end_time, new_end_time, minutes_before, minutes_after,
    unpaid_before, unpaid_after
  ) values (
    r.id, r.company_id, r.start_date, p_start, r.end_date, p_end,
    r.per_diem_rials, v_per_diem, v_reason, p_uid, v_now,
    p_signature_data, v_now,
    r.unit, p_unit, r.day_part, v_part,
    r.start_time, p_start_time, r.end_time, p_end_time, r.requested_minutes, v_minutes,
    case when r.kind = 'leave' then r.unpaid_minutes end, case when r.kind = 'leave' then v_unpaid end
  ) returning id into v_id;

  update public.leave_requests
     set start_date = p_start, end_date = p_end, unit = p_unit, day_part = v_part,
         start_time = p_start_time, end_time = p_end_time,
         requested_minutes = v_minutes, unpaid_minutes = v_unpaid,
         per_diem_rials = v_per_diem, per_diem_by_requester = v_by_requester
   where id = r.id;

  if v_delta <> 0 then
    insert into public.leave_ledger(employee_id, leave_type_id, request_id, entry_type,
                                    delta_minutes, balance_after_minutes, note)
    values (r.employee_id, r.leave_type_id, r.id,
            (case when v_delta < 0 then 'consumption' else 'reversal' end)::public.ledger_entry,
            v_delta, v_balance + v_delta, 'request edited');
  end if;

  -- Procurement: a daily trip whose dates moved goes back to the booking list; a trip that became
  -- an hourly errand leaves it (its booking, if any, had not started).
  if r.kind = 'errand' and r.unit = 'day' and p_unit = 'day' and v_dates_changed then
    update public.travel_bookings set done_at = null, done_by = null, updated_at = now()
     where request_id = r.id and opened_at is not null;
  elsif r.kind = 'errand' and r.unit = 'day' and p_unit = 'hour' then
    delete from public.travel_bookings where request_id = r.id;
  end if;

  -- Values only; never the signature.
  insert into public.audit_log (actor_id, action, entity, entity_id, before, after)
  values (p_uid, 'request.edit', 'leave_requests', r.id,
          jsonb_build_object('unit', r.unit, 'start_date', r.start_date, 'end_date', r.end_date,
                             'day_part', r.day_part, 'start_time', r.start_time, 'end_time', r.end_time,
                             'requested_minutes', r.requested_minutes, 'unpaid_minutes', r.unpaid_minutes,
                             'per_diem_rials', r.per_diem_rials),
          jsonb_build_object('unit', p_unit, 'start_date', p_start, 'end_date', p_end,
                             'day_part', v_part, 'start_time', p_start_time, 'end_time', p_end_time,
                             'requested_minutes', v_minutes, 'unpaid_minutes', v_unpaid,
                             'per_diem_rials', v_per_diem, 'ledger_delta', v_delta,
                             'correction_id', v_id));
  return v_id;
end $_$;

revoke all on function private.edit_request_impl(uuid, uuid, public.leave_unit, date, date, public.day_part, time, time, bigint, text, text, boolean)
  from public, anon, authenticated;

create function public.app_request_edit_preview(
  p_request uuid, p_unit public.leave_unit, p_start date, p_end date,
  p_day_part public.day_part, p_start_time time, p_end_time time)
returns jsonb
language plpgsql stable security definer
set search_path to ''
as $$
declare
  v_uid uuid := auth.uid();
  v_part public.day_part := coalesce(p_day_part, 'full');
  r public.leave_requests%rowtype;
  s record;
  v_minutes integer;
  v_same boolean;
  v_paid integer;
  v_unpaid integer;
  v_out jsonb;
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into r from public.leave_requests where id = p_request;
  if r.id is null then raise exception 'request not found' using errcode = 'P0002'; end if;
  if private.is_test_account(v_uid) or not private.can_edit_request(v_uid, p_request, p_unit) then
    raise exception 'not allowed to edit this request' using errcode = '42501';
  end if;
  if r.status <> 'approved' then
    raise exception 'only an approved request can be edited' using errcode = '22023';
  end if;

  if p_unit is null or p_start is null or p_end is null then
    raise exception 'start and end dates are required' using errcode = '22023';
  end if;
  if p_end < p_start then
    raise exception 'start date must not be after end date' using errcode = '22023';
  end if;
  if p_end - p_start > 366 then
    raise exception 'date range too long' using errcode = '22023';
  end if;
  if p_unit = 'hour' then
    if p_start <> p_end or p_start_time is null or p_end_time is null or p_end_time <= p_start_time then
      raise exception 'end time must be after start time' using errcode = '22023';
    end if;
    if v_part <> 'full' then raise exception 'invalid request shape' using errcode = '22023'; end if;
  else
    if p_start_time is not null or p_end_time is not null
       or (r.kind = 'errand' and v_part <> 'full') then
      raise exception 'invalid request shape' using errcode = '22023';
    end if;
  end if;

  v_same := (p_unit, p_start, p_end, v_part, p_start_time, p_end_time)
    is not distinct from (r.unit, r.start_date, r.end_date, r.day_part, r.start_time, r.end_time);
  if v_same then
    v_minutes := r.requested_minutes;
  else
    v_minutes := public.compute_requested_minutes(
      r.company_id, p_start, p_end, v_part, p_unit, p_start_time, p_end_time, r.kind);
    if v_minutes <= 0
       and not (r.kind = 'leave' and p_unit = 'hour'
                and p_end_time > p_start_time
                and private.is_working_day(r.company_id, p_start)) then
      raise exception 'requested days must be greater than 0 (all days fall on weekend/holiday or dates invalid)'
        using errcode = '22023';
    end if;
  end if;

  if r.kind <> 'leave' then
    return jsonb_build_object('minutes', v_minutes);
  end if;

  select * into s from private.edit_balance_split(r.id, v_minutes, v_uid <> r.employee_id);
  v_paid := s.paid;
  v_unpaid := s.unpaid;
  if v_same and s.error is null then
    v_paid := r.requested_minutes - r.unpaid_minutes;
    v_unpaid := r.unpaid_minutes;
  end if;
  v_out := jsonb_build_object('minutes', v_minutes);
  -- The split reveals the balance (vary the dates and read it off): only for a caller who may read
  -- balances. Everyone else gets the minutes, plus the message of a refused own edit.
  if not (private.is_admin(v_uid) or private.has_perm(v_uid, 'leave_balances', 'read')) then
    if s.error is not null then v_out := v_out || jsonb_build_object('error', s.error); end if;
    return v_out;
  end if;
  v_out := v_out || jsonb_build_object('rule', s.rule,
                                       'paid_before', r.requested_minutes - r.unpaid_minutes,
                                       'unpaid_before', r.unpaid_minutes);
  if s.error is not null then
    v_out := v_out || jsonb_build_object('error', s.error);
  else
    v_out := v_out || jsonb_build_object('paid', v_paid, 'unpaid', v_unpaid);
  end if;
  if s.balance is not null then v_out := v_out || jsonb_build_object('balance', s.balance); end if;
  if s.available is not null then v_out := v_out || jsonb_build_object('available', s.available); end if;
  return v_out;
end $$;
revoke all on function public.app_request_edit_preview(uuid, public.leave_unit, date, date, public.day_part, time, time)
  from public, anon;
grant execute on function public.app_request_edit_preview(uuid, public.leave_unit, date, date, public.day_part, time, time)
  to authenticated;
