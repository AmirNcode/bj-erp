# BJ product guide

BJ brings HR, Sales and configurable ERP tables into one mobile-first app for a manufacturing
company. An administrator issues an employee code and password. No employee email is required.
Farsi reads right to left by default. English is available. Users see Jalali dates and the
database stores Gregorian dates. See [project rules](../PROJECT-RULES.md).

## Leave and approvals

- Employees submit daily and hourly leave or errand requests, check balances and see the calendar.
  Working days exclude weekends and holidays. See [leave calculations](../lib/leave/).
- Annual leave normally stops at the available balance after pending requests. A specific role
  permission allows borrowing. Sick leave can split into paid and unpaid portions.
- Managers and HR follow the configured approval chain. One signature can cover multiple steps
  held by the same approver. Naming a replacement gives no approval authority.
- HR staff with the appropriate permissions maintain employee records, handle corrections and
  review reports. Balance adjustments, usage and reversals appear in the ledger.

See [requirements](REQUIREMENTS.md) FR-71, FR-90, FR-92 and FR-103, and [data model](DATA_MODEL.md).

## Sales

Sales staff track requests for proposals and contracts from a shared customer registry through
stages, items, deadlines, documents and history. Access to prices, guarantees and private customer
details depends on permissions. See [sales helpers](../lib/sales/) and FR-94, FR-98 and FR-99.

## ERP tables

Builders configure tables, fields, forms, links and automations. Staff with access use forms and
edit assigned records. Table rights work alongside module permissions. A save can also update
linked rows. See [ERP screens](ERP-UI.md), [ERP helpers](../lib/erp/) and FR-102 through FR-105.

## Boundaries

One person can hold several roles. The database enforces access even when the interface hides a
control. Different client companies use separate deployments. See [permissions](PERMISSIONS.md),
[design](DESIGN.md) and [security](SECURITY.md).
