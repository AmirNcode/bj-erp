-- Faster signed-in reads: caller-level checks in RLS policies run once per query, not once per row.
-- Spec: docs/specs/2026-12-21-db-read-speed-design.md (D2 - D4, D9, D10).
--
-- Predicates are identical apart from (a) wrapping caller-only `private.*` calls as
-- `( select private.f(( select auth.uid() )) )` (an InitPlan), (b) caller-level arms moved in front of
-- per-row helper arms (D9), and (c) the documented rewrites of profiles_select (D3: same_team /
-- is_direct_manager_of inlined on the row's own columns), leave_requests_select and
-- approval_request_policy_select (D4: caller-level fast arms in front of the per-row check) and the
-- team_leave_calendar view (D10). Visibility is unchanged for everyone; checked by
-- scripts/rls-perf/equivalence.sh over every profile of the live restore.
--
-- Policies by table (44 wrapped + 2 fast-path):
--   absence_watchers: _delete _insert _select _update | approval_delegations: _select
--   approval_executive_settings: _select | approval_steps: _delete_config _insert_config _select _update_config
--   audit_log: _select_admin | companies: _select_authenticated
--   departments: _delete_admin _insert_editor _select_authenticated _update_editor
--   employee_leave_policies: _select | employee_personal_info: _select _update
--   holidays: _delete_editor _insert_editor _select _update_editor | jalali_months: _select
--   leave_allocations: _select | leave_ledger: _select | leave_types: _delete_admin _insert_admin _select _update_admin
--   leave_unpaid_conversions: _select | profiles: _select (D3) _update
--   leave_request_replacement_signoffs: replacement_signoffs_select | roles: _select
--   separation_units: _select | sms_outbox: _select_admin | special_leave_grants: _select
--   user_roles: _select | user_signatures: _owner | work_settings: _delete_admin _insert_editor _select _update_editor
--   home_dismissed_requests: _own_read (bare auth.uid())
--   fast path (D4): leave_requests_select, approval_request_policy_select
-- Left alone: leave_request_approvals_select, separation(_signoffs)_select (take a row column).

-- ---------------------------------------------------------------- helpers (D3)
create function private.caller_company_id(uid uuid) returns uuid
  language sql stable security definer set search_path = ''
as $$ select company_id from public.profiles where id = uid; $$;
create function private.caller_department_id(uid uuid) returns uuid
  language sql stable security definer set search_path = ''
as $$ select department_id from public.profiles where id = uid; $$;
revoke all on function private.caller_company_id(uuid) from public, anon;
grant execute on function private.caller_company_id(uuid) to authenticated;
revoke all on function private.caller_department_id(uuid) from public, anon;
grant execute on function private.caller_department_id(uuid) to authenticated;
comment on function private.caller_company_id(uuid) is
  'RLS helper: the profile''s company, no active filter; SECURITY DEFINER so a profiles policy can read it without recursing.';
comment on function private.caller_department_id(uuid) is
  'RLS helper: the profile''s department, no active filter; SECURITY DEFINER so a profiles policy can read it without recursing.';

-- ---------------------------------------------------------------- absence_watchers
alter policy absence_watchers_delete on public.absence_watchers using (
  ( select private.has_perm(( select auth.uid() ), 'approval_steps'::text, 'edit'::text) )
  and (company_id = ( select private.caller_company() as caller_company)));
alter policy absence_watchers_insert on public.absence_watchers with check (
  ( select private.has_perm(( select auth.uid() ), 'approval_steps'::text, 'edit'::text) )
  and (company_id = ( select private.caller_company() as caller_company)));
alter policy absence_watchers_select on public.absence_watchers using (
  (user_id = ( select auth.uid() ))
  or (( select private.has_perm(( select auth.uid() ), 'approval_steps'::text, 'read'::text) )
      and (company_id = ( select private.caller_company() as caller_company))));
alter policy absence_watchers_update on public.absence_watchers using (
  ( select private.has_perm(( select auth.uid() ), 'approval_steps'::text, 'edit'::text) )
  and (company_id = ( select private.caller_company() as caller_company)))
with check (
  ( select private.has_perm(( select auth.uid() ), 'approval_steps'::text, 'edit'::text) )
  and (company_id = ( select private.caller_company() as caller_company)));

-- ---------------------------------------------------------------- approval_delegations / executive settings
alter policy approval_delegations_select on public.approval_delegations using (
  ( select private.is_active(( select auth.uid() )) )
  and exists (select 1 from public.profiles me
               where me.id = ( select auth.uid() ) and me.company_id = approval_delegations.company_id)
  and (principal_id = ( select auth.uid() ) or delegate_id = ( select auth.uid() )
       or ( select private.is_admin(( select auth.uid() )) )));
alter policy approval_executive_settings_select on public.approval_executive_settings using (
  ( select private.is_active(( select auth.uid() )) )
  and exists (select 1 from public.profiles p
               where p.id = ( select auth.uid() ) and p.company_id = approval_executive_settings.company_id));

-- ---------------------------------------------------------------- approval_steps
alter policy approval_steps_delete_config on public.approval_steps using (
  ( select private.has_perm(( select auth.uid() ), 'approval_steps'::text, 'edit'::text) )
  and (company_id = ( select private.caller_company() as caller_company)));
alter policy approval_steps_insert_config on public.approval_steps with check (
  ( select private.has_perm(( select auth.uid() ), 'approval_steps'::text, 'edit'::text) )
  and (company_id = ( select private.caller_company() as caller_company)));
alter policy approval_steps_select on public.approval_steps using (
  ( select private.is_active(( select auth.uid() )) ));
alter policy approval_steps_update_config on public.approval_steps using (
  ( select private.has_perm(( select auth.uid() ), 'approval_steps'::text, 'edit'::text) )
  and (company_id = ( select private.caller_company() as caller_company)))
with check (
  ( select private.has_perm(( select auth.uid() ), 'approval_steps'::text, 'edit'::text) )
  and (company_id = ( select private.caller_company() as caller_company)));

-- ---------------------------------------------------------------- audit_log / companies
alter policy audit_log_select_admin on public.audit_log using (
  ( select private.is_admin(( select auth.uid() )) ));
alter policy companies_select_authenticated on public.companies using (
  ( select private.is_active(( select auth.uid() )) ));

-- ---------------------------------------------------------------- departments
alter policy departments_delete_admin on public.departments using (
  ( select private.is_admin(( select auth.uid() )) ));
alter policy departments_insert_editor on public.departments with check (
  ( select private.has_perm(( select auth.uid() ), 'departments'::text, 'edit'::text) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))));
alter policy departments_select_authenticated on public.departments using (
  ( select private.is_active(( select auth.uid() )) ));
alter policy departments_update_editor on public.departments using (
  ( select private.has_perm(( select auth.uid() ), 'departments'::text, 'edit'::text) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))))
with check (
  ( select private.has_perm(( select auth.uid() ), 'departments'::text, 'edit'::text) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))));

-- ---------------------------------------------------------------- employee_leave_policies / leave_allocations (D9)
alter policy employee_leave_policies_select on public.employee_leave_policies using (
  ( select private.is_active(( select auth.uid() )) )
  and (( select private.reads_balances(( select auth.uid() )) )
       or (employee_id = ( select auth.uid() ))
       or private.is_direct_manager_of(( select auth.uid() ), employee_id)));
alter policy leave_allocations_select on public.leave_allocations using (
  ( select private.is_active(( select auth.uid() )) )
  and (( select private.reads_balances(( select auth.uid() )) )
       or (employee_id = ( select auth.uid() ))
       or private.is_direct_manager_of(( select auth.uid() ), employee_id)));

-- ---------------------------------------------------------------- employee_personal_info
alter policy employee_personal_info_select on public.employee_personal_info using (
  ( select private.is_active(( select auth.uid() )) )
  and ((employee_id = ( select auth.uid() ))
       or (( select private.has_perm(( select auth.uid() ), 'personal_info'::text, 'read'::text) )
           and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))))));
alter policy employee_personal_info_update on public.employee_personal_info using (
  ( select private.is_active(( select auth.uid() )) )
  and (((employee_id = ( select auth.uid() ))
        and ( select private.has_perm(( select auth.uid() ), 'personal_info_own'::text, 'edit'::text) ))
       or ((employee_id <> ( select auth.uid() ))
           and ( select private.has_perm(( select auth.uid() ), 'personal_info'::text, 'edit'::text) )
           and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() )))
           and (( select private.is_admin(( select auth.uid() )) )
                or private.can_act_on(( select auth.uid() ), employee_id)))))
with check (
  ( select private.is_active(( select auth.uid() )) )
  and (((employee_id = ( select auth.uid() ))
        and ( select private.has_perm(( select auth.uid() ), 'personal_info_own'::text, 'edit'::text) ))
       or ((employee_id <> ( select auth.uid() ))
           and ( select private.has_perm(( select auth.uid() ), 'personal_info'::text, 'edit'::text) )
           and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))))));

-- ---------------------------------------------------------------- holidays
alter policy holidays_delete_editor on public.holidays using (
  ( select private.has_perm(( select auth.uid() ), 'holidays'::text, 'edit'::text) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))));
alter policy holidays_insert_editor on public.holidays with check (
  ( select private.has_perm(( select auth.uid() ), 'holidays'::text, 'edit'::text) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))));
alter policy holidays_select on public.holidays using (
  ( select private.is_active(( select auth.uid() )) ));
alter policy holidays_update_editor on public.holidays using (
  ( select private.has_perm(( select auth.uid() ), 'holidays'::text, 'edit'::text) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))))
with check (
  ( select private.has_perm(( select auth.uid() ), 'holidays'::text, 'edit'::text) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))));

-- ---------------------------------------------------------------- jalali_months
alter policy jalali_months_select on public.jalali_months using (
  ( select private.is_active(( select auth.uid() )) ));

-- ---------------------------------------------------------------- leave_ledger (D9)
alter policy leave_ledger_select on public.leave_ledger using (
  ( select private.is_active(( select auth.uid() )) )
  and (( select private.reads_balances(( select auth.uid() )) )
       or (employee_id = ( select auth.uid() ))
       or private.is_direct_manager_of(( select auth.uid() ), employee_id)
       or private.is_department_manager_of(( select auth.uid() ), employee_id)));

-- ---------------------------------------------------------------- leave_request_replacement_signoffs
alter policy replacement_signoffs_select on public.leave_request_replacement_signoffs using (
  ((replacement_id = ( select auth.uid() )) and ( select private.is_active(( select auth.uid() )) ))
  or public.app_can_read_approval_request(request_id));

-- ---------------------------------------------------------------- leave_types
alter policy leave_types_delete_admin on public.leave_types using (
  ( select private.is_admin(( select auth.uid() )) ));
alter policy leave_types_insert_admin on public.leave_types with check (
  ( select private.is_admin(( select auth.uid() )) ));
alter policy leave_types_select on public.leave_types using (
  ( select private.is_active(( select auth.uid() )) ));
alter policy leave_types_update_admin on public.leave_types using (
  ( select private.is_admin(( select auth.uid() )) ))
with check (
  ( select private.is_admin(( select auth.uid() )) ));

-- ---------------------------------------------------------------- leave_unpaid_conversions
alter policy leave_unpaid_conversions_select on public.leave_unpaid_conversions using (
  (company_id = ( select private.caller_company() as caller_company))
  and ((employee_id = ( select auth.uid() ))
       or ( select private.is_admin(( select auth.uid() )) )
       or ( select private.has_perm(( select auth.uid() ), 'leave_balances'::text, 'read'::text) )
       or ( select private.has_perm(( select auth.uid() ), 'reports'::text, 'read'::text) )));

-- ---------------------------------------------------------------- profiles (D3)
alter policy profiles_select on public.profiles using (
  id = ( select auth.uid() )
  or ( ( select private.is_active(( select auth.uid() )) )
       and ( ( select private.reads_people(( select auth.uid() )) )
             or ( department_id is not null
                  and company_id    = ( select private.caller_company_id(( select auth.uid() )) )
                  and department_id = ( select private.caller_department_id(( select auth.uid() )) )
                  and not ( select private.is_test_account(( select auth.uid() )) ) )
             or ( manager_id = ( select auth.uid() )
                  and company_id = ( select private.caller_company_id(( select auth.uid() )) ) ) ) ) );
alter policy profiles_update on public.profiles using (
  ( select private.is_active(( select auth.uid() )) )
  and (( select private.is_admin(( select auth.uid() )) )
       or ( select private.has_perm(( select auth.uid() ), 'people'::text, 'edit'::text) )
       or (id = ( select auth.uid() ))))
with check (
  ( select private.is_active(( select auth.uid() )) )
  and (( select private.is_admin(( select auth.uid() )) )
       or ( select private.has_perm(( select auth.uid() ), 'people'::text, 'edit'::text) )
       or (id = ( select auth.uid() ))));

-- ---------------------------------------------------------------- roles / separation_units / sms_outbox / special grants
alter policy roles_select on public.roles using (
  ( select private.is_active(( select auth.uid() )) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))));
alter policy separation_units_select on public.separation_units using (
  ( select private.is_active(( select auth.uid() )) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))));
alter policy sms_outbox_select_admin on public.sms_outbox using (
  (event <> 'password_reset'::text)
  and ( select private.is_admin(( select auth.uid() )) )
  and (company_id = ( select private.caller_company() as caller_company)));
alter policy special_leave_grants_select on public.special_leave_grants using (
  ( select private.is_active(( select auth.uid() )) )
  and ((employee_id = ( select auth.uid() ))
       or (( select private.has_perm(( select auth.uid() ), 'special_leave'::text, 'edit'::text) )
           and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))))));

-- ---------------------------------------------------------------- user_roles (D9)
alter policy user_roles_select on public.user_roles using (
  ( select private.is_active(( select auth.uid() )) )
  and (( select private.reads_people(( select auth.uid() )) )
       or (user_id = ( select auth.uid() ))
       or private.is_direct_manager_of(( select auth.uid() ), user_id)));

-- ---------------------------------------------------------------- user_signatures
alter policy user_signatures_owner on public.user_signatures using (
  (user_id = ( select auth.uid() )) and ( select private.is_active(( select auth.uid() )) ))
with check (
  (user_id = ( select auth.uid() )) and ( select private.is_active(( select auth.uid() )) ));

-- ---------------------------------------------------------------- work_settings
alter policy work_settings_delete_admin on public.work_settings using (
  ( select private.is_admin(( select auth.uid() )) )
  and (company_id = ( select private.caller_company() as caller_company)));
alter policy work_settings_insert_editor on public.work_settings with check (
  ( select private.has_perm(( select auth.uid() ), 'work_settings'::text, 'edit'::text) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))));
alter policy work_settings_select on public.work_settings using (
  ( select private.is_active(( select auth.uid() )) ));
alter policy work_settings_update_editor on public.work_settings using (
  ( select private.has_perm(( select auth.uid() ), 'work_settings'::text, 'edit'::text) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))))
with check (
  ( select private.has_perm(( select auth.uid() ), 'work_settings'::text, 'edit'::text) )
  and (company_id = ( select p.company_id from public.profiles p where p.id = ( select auth.uid() ))));

-- ---------------------------------------------------------------- home_dismissed_requests
alter policy home_dismissed_requests_own_read on public.home_dismissed_requests using (
  employee_id = ( select auth.uid() ));

-- ---------------------------------------------------------------- D4 fast paths
-- can_read_approval_request grants exactly these two cases (own request in the caller's company;
-- leave_requests read permission in the caller's company); the fast arms answer first.
alter policy leave_requests_select on public.leave_requests using (
  ( ( select private.is_active(( select auth.uid() )) )
    and employee_id = ( select auth.uid() )
    and company_id = ( select private.caller_company_id(( select auth.uid() )) ) )
  or ( ( select private.has_perm(( select auth.uid() ), 'leave_requests'::text, 'read'::text) )
       and company_id = ( select private.caller_company_id(( select auth.uid() )) ) )
  or public.app_can_read_approval_request(id));
alter policy approval_request_policy_select on public.approval_request_policy using (
  ( ( select private.has_perm(( select auth.uid() ), 'leave_requests'::text, 'read'::text) )
    and company_id = ( select private.caller_company_id(( select auth.uid() )) ) )
  or public.app_can_read_approval_request(request_id));

-- ---------------------------------------------------------------- D10 team_leave_calendar
-- Same columns, joins and filters; caller-level arms are InitPlans and the reads_calendar arm is first.
create or replace view public.team_leave_calendar as
 SELECT lr.id,
    lr.employee_id,
    p.full_name AS employee_name,
    p.department_id,
    lr.kind,
    lr.leave_type_id,
    lt.name_fa AS leave_type_name_fa,
    lt.name_en AS leave_type_name_en,
    lt.color AS leave_type_color,
    lr.start_date,
    lr.end_date,
    lr.day_part,
    lr.unit,
    lr.start_time,
    lr.end_time,
    lr.requested_minutes,
    lr.status
   FROM ((public.leave_requests lr
     JOIN public.profiles p ON ((p.id = lr.employee_id)))
     LEFT JOIN public.leave_types lt ON ((lt.id = lr.leave_type_id)))
  WHERE (( SELECT private.is_active(( SELECT auth.uid() AS uid)) ) AND (lr.status = ANY (ARRAY['pending'::public.leave_status, 'approved'::public.leave_status])) AND (( SELECT private.reads_calendar(( SELECT auth.uid() AS uid)) ) OR (lr.employee_id = ( SELECT auth.uid() AS uid)) OR (lr.replacement_id = ( SELECT auth.uid() AS uid)) OR private.same_team(( SELECT auth.uid() AS uid), lr.employee_id)))
UNION ALL
 SELECT e.id,
    lr.employee_id,
    p.full_name AS employee_name,
    p.department_id,
    lr.kind,
    lr.leave_type_id,
    NULL::text AS leave_type_name_fa,
    NULL::text AS leave_type_name_en,
    NULL::text AS leave_type_color,
    (e.old_end_date + 1) AS start_date,
    e.new_end_date AS end_date,
    lr.day_part,
    lr.unit,
    lr.start_time,
    lr.end_time,
    0 AS requested_minutes,
    'pending'::public.leave_status AS status
   FROM ((public.errand_extensions e
     JOIN public.leave_requests lr ON ((lr.id = e.request_id)))
     JOIN public.profiles p ON ((p.id = lr.employee_id)))
  WHERE ((e.status = 'pending'::text) AND (lr.status = 'approved'::public.leave_status) AND ( SELECT private.is_active(( SELECT auth.uid() AS uid)) ) AND (( SELECT private.reads_calendar(( SELECT auth.uid() AS uid)) ) OR (lr.employee_id = ( SELECT auth.uid() AS uid)) OR private.same_team(( SELECT auth.uid() AS uid), lr.employee_id)));
