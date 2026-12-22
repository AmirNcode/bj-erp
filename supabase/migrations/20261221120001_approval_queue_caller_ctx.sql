-- Approval queue: evaluate the caller's id / admin / HR checks once, not per leave request.
-- `materialized` is required: a CTE referenced once is inlined and its STABLE calls
-- would land back in the per-row filter. Same visibility as before.
create or replace function public.app_approval_queue(p_status public.leave_status default 'pending')
returns jsonb language sql stable security definer set search_path = '' as $$
  with me as materialized (
    select auth.uid() as id,
           private.is_admin(auth.uid()) as admin,
           private.has_perm(auth.uid(), 'leave_requests', 'read') as hr
  )
  select coalesce(jsonb_agg(public.app_request_approval_context(r.id) order by r.created_at), '[]')
    from me, public.leave_requests r
   where r.status = p_status
     and private.can_read_approval_request(me.id, r.id)
     and (r.employee_id <> me.id or me.admin or me.hr);
$$;
