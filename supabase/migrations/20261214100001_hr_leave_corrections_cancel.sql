-- FR-103 (2026-12-14): HR cancels an approved leave of anyone they may edit, on any date.
--   * public.app_hr_cancel_request: the paid part returns to the balance, the request becomes
--     cancelled, a request_corrections row (action 'cancel') and an audit row record it.
--     cancel_leave_request is not changed.
--   * request_trip_corrections (and its private reader) gain action, unpaid_before, unpaid_after.
--   * app_approval_history_v2 rows carry unpaid_minutes (body copied from supabase/schema.sql,
--     one added line).
-- Needs 20261214100000_hr_leave_corrections_edit.sql (request_corrections columns).

create function public.app_hr_cancel_request(
  p_request uuid, p_reason text, p_signature_data text, p_signature_authorized boolean)
returns uuid
language plpgsql security definer
set search_path to ''
as $$
declare
  v_uid uuid := auth.uid();
  v_reason text := btrim(coalesce(p_reason, ''));
  r public.leave_requests%rowtype;
  lt public.leave_types%rowtype;
  v_paid integer;
  v_returned integer := 0;
  v_now timestamptz;
  v_rows integer;
  v_id uuid;
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if not private.is_active(v_uid) then raise exception 'account is inactive' using errcode = '42501'; end if;
  select * into r from public.leave_requests where id = p_request;
  if r.id is null then raise exception 'request not found' using errcode = 'P0002'; end if;
  if r.company_id is distinct from (select p.company_id from public.profiles p where p.id = v_uid)
     or private.is_test_account(v_uid) then
    raise exception 'not allowed to cancel this request' using errcode = '42501';
  end if;
  if r.kind <> 'leave' or r.status <> 'approved' then
    raise exception 'only an approved request can be cancelled here' using errcode = '22023';
  end if;
  if r.employee_id = v_uid then
    raise exception 'you cannot cancel your own approved leave here' using errcode = '22023';
  end if;
  if not private.can_edit_request(v_uid, p_request, r.unit) then
    raise exception 'not allowed to cancel this request' using errcode = '42501';
  end if;
  if v_reason = '' then raise exception 'a reason is required' using errcode = '22023'; end if;
  if char_length(v_reason) > 1000 then raise exception 'reason is too long' using errcode = '22023'; end if;
  if not coalesce(p_signature_authorized, false) or p_signature_data is null
     or p_signature_data !~ '^data:image/png;base64,[A-Za-z0-9+/]+=*$' then
    raise exception 'signature is required' using errcode = '22023';
  end if;

  -- Lock order: the company's approval lock, then the employee's leave lock.
  perform private.approval_lock(r.company_id);
  perform pg_advisory_xact_lock(hashtextextended('leave:' || r.employee_id::text, 0));
  select * into r from public.leave_requests where id = p_request for update;
  if r.id is null then raise exception 'request not found' using errcode = 'P0002'; end if;
  -- The gate again: roles, activity and the request itself may have changed while waiting.
  if not private.is_active(v_uid) then raise exception 'account is inactive' using errcode = '42501'; end if;
  if r.company_id is distinct from (select p.company_id from public.profiles p where p.id = v_uid)
     or private.is_test_account(v_uid) then
    raise exception 'not allowed to cancel this request' using errcode = '42501';
  end if;
  if r.kind <> 'leave' or r.status <> 'approved' then
    raise exception 'only an approved request can be cancelled here' using errcode = '22023';
  end if;
  if r.employee_id = v_uid then
    raise exception 'you cannot cancel your own approved leave here' using errcode = '22023';
  end if;
  if not private.can_edit_request(v_uid, p_request, r.unit) then
    raise exception 'not allowed to cancel this request' using errcode = '42501';
  end if;

  select * into lt from public.leave_types where id = r.leave_type_id;
  v_paid := r.requested_minutes - r.unpaid_minutes;
  -- Time already converted to unpaid after the leave began is not given back (owner decision D5).
  if coalesce(lt.affects_balance, false) and v_paid > 0
     and exists (select 1 from public.leave_unpaid_conversions c
                  where c.employee_id = r.employee_id and c.leave_type_id = r.leave_type_id
                    and (c.converted_at at time zone 'Asia/Tehran')::date >= r.start_date) then
    raise exception 'leave was already converted to unpaid' using errcode = '22023';
  end if;

  v_now := clock_timestamp();
  update public.leave_requests
     set status = 'cancelled', decided_by = v_uid, decided_at = v_now
   where id = r.id and status = 'approved';
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'only an approved request can be cancelled here' using errcode = '22023';
  end if;

  if coalesce(lt.affects_balance, false) and v_paid > 0 then
    insert into public.leave_ledger(employee_id, leave_type_id, request_id, entry_type,
                                    delta_minutes, balance_after_minutes, note)
    values (r.employee_id, r.leave_type_id, r.id, 'reversal', v_paid,
            public.current_leave_balance(r.employee_id, r.leave_type_id) + v_paid,
            'request cancelled by HR');
    v_returned := v_paid;
  end if;

  insert into public.request_corrections (
    request_id, company_id, old_start_date, new_start_date, old_end_date, new_end_date,
    per_diem_before, per_diem_after, reason, corrected_by, corrected_at,
    signature_data, signature_consent_at,
    old_unit, new_unit, old_day_part, new_day_part,
    old_start_time, new_start_time, old_end_time, new_end_time,
    minutes_before, minutes_after, unpaid_before, unpaid_after, action
  ) values (
    r.id, r.company_id, r.start_date, r.start_date, r.end_date, r.end_date,
    r.per_diem_rials, r.per_diem_rials, v_reason, v_uid, v_now,
    p_signature_data, v_now,
    r.unit, r.unit, r.day_part, r.day_part,
    r.start_time, r.start_time, r.end_time, r.end_time,
    r.requested_minutes, 0, r.unpaid_minutes, 0, 'cancel'
  ) returning id into v_id;

  -- Values only; never the signature.
  insert into public.audit_log (actor_id, action, entity, entity_id, after)
  values (v_uid, 'leave.hr_cancel', 'leave_requests', r.id,
          jsonb_build_object('employee_id', r.employee_id, 'paid_minutes_returned', v_returned,
                             'unpaid_minutes_dropped', r.unpaid_minutes, 'correction_id', v_id));
  return v_id;
end $$;
revoke all on function public.app_hr_cancel_request(uuid, text, text, boolean) from public, anon;
grant execute on function public.app_hr_cancel_request(uuid, text, text, boolean) to authenticated;

-- Readers of the correction history: three more columns at the end.
drop function public.request_trip_corrections(uuid);
drop function private.request_data_request_trip_corrections(uuid, boolean);

create function private.request_data_request_trip_corrections(p_id uuid, p_print boolean)
returns table(old_start_date date, new_start_date date, old_end_date date, new_end_date date,
  per_diem_before bigint, per_diem_after bigint, reason text, corrected_by_name text,
  corrected_at timestamp with time zone, old_unit public.leave_unit, new_unit public.leave_unit,
  old_day_part public.day_part, new_day_part public.day_part,
  old_start_time time without time zone, new_start_time time without time zone,
  old_end_time time without time zone, new_end_time time without time zone,
  minutes_before integer, minutes_after integer,
  action text, unpaid_before integer, unpaid_after integer)
language plpgsql stable security definer
set search_path to ''
as $$
begin
  if not (private.can_read_approval_request(auth.uid(),p_id) or
    (p_print and private.can_print_finance_request(auth.uid(),p_id))) then
    raise exception 'request not found' using errcode = 'P0002';
  end if;
  return query
    select c.old_start_date, c.new_start_date, c.old_end_date, c.new_end_date,
           c.per_diem_before, c.per_diem_after, c.reason, p.full_name, c.corrected_at,
           c.old_unit, c.new_unit, c.old_day_part, c.new_day_part,
           c.old_start_time, c.new_start_time, c.old_end_time, c.new_end_time,
           c.minutes_before, c.minutes_after,
           c.action, c.unpaid_before, c.unpaid_after
      from public.request_corrections c
      left join public.profiles p on p.id = c.corrected_by
     where c.request_id = p_id
     order by c.corrected_at;
end $$;
revoke all on function private.request_data_request_trip_corrections(uuid, boolean) from public, anon, authenticated;

create function public.request_trip_corrections(p_id uuid)
returns table(old_start_date date, new_start_date date, old_end_date date, new_end_date date,
  per_diem_before bigint, per_diem_after bigint, reason text, corrected_by_name text,
  corrected_at timestamp with time zone, old_unit public.leave_unit, new_unit public.leave_unit,
  old_day_part public.day_part, new_day_part public.day_part,
  old_start_time time without time zone, new_start_time time without time zone,
  old_end_time time without time zone, new_end_time time without time zone,
  minutes_before integer, minutes_after integer,
  action text, unpaid_before integer, unpaid_after integer)
language sql stable security definer
set search_path to ''
as $$
 select * from private.request_data_request_trip_corrections(p_id,false);
$$;
revoke all on function public.request_trip_corrections(uuid) from public, anon;
grant execute on function public.request_trip_corrections(uuid) to authenticated;

create or replace function public.app_approval_history_v2(p_limit integer DEFAULT 20, p_offset integer DEFAULT 0, p_query text DEFAULT ''::text, p_status text DEFAULT 'all'::text, p_kind text DEFAULT 'all'::text) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  with me as (
    select p.id, p.company_id, private.is_admin(p.id) as admin
      from public.profiles p
     where p.id = auth.uid() and private.is_active(p.id)
  ), hits as (
    select r.id, coalesce(r.decided_at, max(a.created_at), r.created_at) as decided_at
      from me
      join public.leave_requests r on r.company_id = me.company_id and r.status <> 'pending'
      left join public.leave_request_approvals a on a.request_id = r.id
     join public.profiles employee on employee.id=r.employee_id
     where (p_status='all' or r.status::text=p_status)
       and (p_kind='all' or r.kind::text=p_kind)
       and (coalesce(btrim(p_query),'')='' or position(lower(translate(btrim(p_query),'۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩','01234567890123456789')) in lower(concat_ws(' ',employee.full_name,employee.personnel_no,r.serial_year::text||'-'||lpad(r.serial_seq::text,4,'0'))))>0)
       and (me.admin or private.has_perm(me.id,'leave_requests','read')
        or exists (select 1 from public.leave_request_approvals x
                    where x.request_id = r.id and x.approver_id = me.id))
     group by r.id
  ), page as (
    select * from hits order by decided_at desc, id
     limit least(greatest(coalesce(p_limit, 20), 1), 100) offset greatest(coalesce(p_offset, 0), 0)
  )
  select jsonb_build_object(
    'total', (select count(*) from hits),
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'employee_id',r.employee_id, 'per_diem_rials',r.per_diem_rials,
        'day_part',r.day_part,'created_at',r.created_at,'signature_consent_at',r.signature_consent_at,
        'approver_signature_consent_at',r.approver_signature_consent_at,
        'kind', r.kind,
        'status', r.status,
        'serial_year', r.serial_year,
        'serial_seq', r.serial_seq,
        'employee_name', e.full_name,
        'personnel_no', e.personnel_no,
        'department_name_fa', d.name_fa,
        'department_name_en', d.name_en,
        'leave_type_name_fa', lt.name_fa,
        'leave_type_name_en', lt.name_en,
        'unit', r.unit,
        'start_date', r.start_date,
        'end_date', r.end_date,
        'start_time', r.start_time,
        'end_time', r.end_time,
        'requested_minutes', r.requested_minutes,
        'unpaid_minutes', r.unpaid_minutes,
        'errand_location', r.errand_location,
        'decided_at', pg.decided_at,
        'my_decisions', coalesce((
          select jsonb_agg(jsonb_build_object('decision', a.decision, 'at', a.created_at, 'note', a.note)
                           order by a.created_at)
            from public.leave_request_approvals a
           where a.request_id = r.id and a.approver_id = auth.uid()), '[]'::jsonb)
      ) order by pg.decided_at desc, pg.id)
        from page pg
        join public.leave_requests r on r.id = pg.id
        join public.profiles e on e.id = r.employee_id
        left join public.departments d on d.id = e.department_id
        left join public.leave_types lt on lt.id = r.leave_type_id), '[]'::jsonb));
$$;
