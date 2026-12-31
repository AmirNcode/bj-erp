# Who can access BJ data

[The request proxy](../proxy.ts) checks session claims and refreshes the session when needed.
Server actions that use [requireCaller](../lib/auth/context.ts) require a signed-in user
and can also require a role, permission or company profile.

The [permission catalog](../lib/permissions/catalog.ts) lists the permissions BJ exposes.
Postgres enforces access through row-level security policies and database functions.
The names below point to the [current schema](../supabase/schema.sql).

| Data | Actors | Controls |
| --- | --- | --- |
| Leave balances | Active employees, their direct and department managers, and authorized balance readers | `leave_ledger_select` checks account activity and allows an employee's own rows, rows covered by a management relationship or rows available through `reads_balances`. |
| Sales change history | Sales activity readers | `app_sales_activity` calls `private.sales_company` to require `sales_activity` read access and identify the caller's company. |
| ERP tables | Table builders and users with assigned roles | `private.erp_can` checks the table's company first. Builders have access. For non-builders, retired tables or modules and test accounts are excluded. Other users need ERP read access and a role granting the requested level or higher. The levels increase from view to form to edit. |
| User feedback and its screenshots | The administrator; a copy without names on the owner's home server | Tables in `private` without grants. `app_admin_feedback` and its image, save and clear functions call `private.require_admin`. Any active user can send through `app_submit_feedback` but cannot read anything back. The home server's SSH key can only run the [export script](../deploy/liara/feedback-export.sh) through the [gate](../deploy/liara/feedback-gate.sh). Feedback is excluded from database dumps. |
| View as sessions | Administrators acting as another user | `private.view_as_pre_request` checks that the caller is still an administrator and the session belongs to the administrator, remains open and unexpired, and targets an active account. |

The database itself calls two outside addresses, both with a plain read and nothing about BJ, its users or its data
in the request: `apiv2.nobitex.ir` and `api.wallex.ir`, for the dollar rate (`private.erp_fx_send`). It does so only while a
currency is set to Market. Answers are treated as untrusted: anything unreadable or far from the last rate is dropped.
(Text messages go out separately, see the SMS settings.)

The [deployment hook script](../deploy/lib/sync-view-as-hook.sql) configures PostgREST
to run the View as check before requests when the function exists.

## Checking an access change

Use an isolated sandbox with synthetic records. Repeat the same action with an authorized
user and a user outside the permitted scope. Check the returned data and any saved changes.
A hidden button alone cannot prove that Postgres refused access.
