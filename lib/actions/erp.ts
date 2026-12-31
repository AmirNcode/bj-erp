'use server';

/**
 * FR-102 ERP tables engine. Every read and write goes through the guarded app_erp_* SECURITY
 * DEFINER functions (no client table grants). Errors come back as `{ ok: false, code, … }`
 * (see lib/erp/errors.ts); callers refetch or `router.refresh()`, nothing is revalidated here.
 */

import { requireCaller } from '@/lib/auth/context';
import { parseErpError } from '@/lib/erp/errors';
import type { Json } from '@/lib/supabase/types';
import type {
  Access, AccessRow, Automation, AutomationInput, CellValue, City, CityInput, CurrencyInput, Places, ErpBootstrap, ErpCurrency, ErpField, ErpForm, ErpFormDef, ErpModule, ErpResult,
  ErpRow, ErpTable, ErpTableSummary, FieldConfig, FieldInput, FieldType, FormInput, FormRowOption, GridPrefs, HistoryEntry, LinkDelta, LinkOption, ModuleInput, NewRowInput, SubmitResult,
  MyRow, Person, RowDetail, RowLinks, RowQuery, RowsPage, SavedRow, TableInput, TableWork, TypeChangePreview, WorkList,
  AutomationRun, ErpView, FxStatus, RateMap, UiPrefs, ViewInput, WorkFilter,
} from '@/lib/erp/types';

type Rpc = { data: unknown; error: { message?: string; code?: string; details?: string | null } | null };

const json = (v: unknown) => v as Json;
const op = () => crypto.randomUUID();

function done<T>(r: Rpc): ErpResult<T> {
  if (r.error) return { ok: false, ...parseErpError(r.error) };
  return { ok: true, data: r.data as T };
}

const denied = { ok: false, code: 'forbidden' } as const;

export async function erpBootstrap(): Promise<ErpResult<ErpBootstrap>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_bootstrap'));
}

export async function erpTable(id: string): Promise<ErpResult<ErpTable>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_table', { p_table: id }));
}

export async function erpRows(table: string, query: RowQuery): Promise<ErpResult<RowsPage>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_rows', { p_table: table, p_query: json(query) }));
}

export async function erpRow(id: string): Promise<ErpResult<RowDetail>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_row', { p_row: id }));
}

/** `beforeSeq` is a bigint travelling as text. */
export async function erpRowHistory(id: string, beforeSeq?: string): Promise<ErpResult<HistoryEntry[]>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_row_history', { p_row: id, p_before_seq: beforeSeq ?? null }));
}

/** With `table`: only people who can open that table (person cells). Without: everyone (filters, conditions). */
export async function erpPeople(search: string, table?: string): Promise<ErpResult<Person[]>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_people', { p_search: search, ...(table ? { p_table: table } : {}) }));
}

export async function erpAccess(table: string): Promise<ErpResult<AccessRow[]>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_access', { p_table: table }));
}

export async function saveModule(p: ModuleInput): Promise<ErpResult<ErpModule>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_module', { p: json({ client_op: op(), ...p }) }));
}

export async function retireModule(id: string, retired: boolean): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_retire_module', { p_id: id, p_retired: retired }));
}

export async function saveTable(p: TableInput): Promise<ErpResult<ErpTableSummary & { primary_field_id: string }>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_table', { p: json({ client_op: op(), ...p }) }));
}

export async function retireTable(id: string, retired: boolean): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_retire_table', { p_id: id, p_retired: retired }));
}

export async function saveField(p: FieldInput): Promise<ErpResult<ErpField>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_field', { p: json({ client_op: op(), ...p }) }));
}

export async function moveField(id: string, to: number): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_move_field', { p_field: id, p_to: to }));
}

/** The Fields menu's Apply: moves from `orderMoves`, in order; stops at the first error. */
export async function moveFields(moves: { id: string; to: number }[]): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  for (const m of moves) {
    const r = done<null>(await c.supabase.rpc('app_erp_move_field', { p_field: m.id, p_to: m.to }));
    if (!r.ok) return r;
  }
  return { ok: true, data: null };
}

/** `active: false` retires the field, `true` restores it. */
export async function retireField(id: string, active: boolean): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_retire_field', { p_id: id, p_active: active }));
}

export async function setPrimary(table: string, field: string): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_set_primary', { p_table: table, p_field: field }));
}

export async function changeType(
  field: string, type: FieldType, config: FieldConfig, dryRun: boolean
): Promise<ErpResult<TypeChangePreview | ErpField>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_change_type', {
    p_field: field, p_type: type, p_config: json(config), p_dry_run: dryRun,
  }));
}

export async function setAccess(table: string, rows: { role_id: string; level: Access }[]): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_set_access', { p_table: table, p_rows: json(rows) }));
}

export async function saveCurrency(p: CurrencyInput): Promise<ErpResult<ErpCurrency>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_currency', { p: json({ client_op: op(), ...p }) }));
}

export async function retireCurrency(id: string, active: boolean): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_retire_currency', { p_id: id, p_active: active }));
}

/** Every currency's rate now; a page opened yesterday still holds yesterday's (FR-107). */
export async function erpRates(): Promise<ErpResult<RateMap>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_rates'));
}

/** The market reading behind Market currencies (builders). */
export async function fxStatus(): Promise<ErpResult<FxStatus>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_fx_status'));
}

/** Asks both exchanges now; the answer arrives within a minute or two, see `fxStatus`. */
export async function fxRefresh(): Promise<ErpResult<FxStatus>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_fx_refresh'));
}

/** Provinces and cities for Settings › Cities (builders). */
export async function erpPlaces(): Promise<ErpResult<Places>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_places'));
}

export async function saveCity(p: CityInput): Promise<ErpResult<City>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_city', { p: json(p) }));
}

/** `clientOp` stays the same through the retries of one save; `confirm` = the token of a confirmed plan (FR-105). */
type SaveOptions = { clientOp?: string; confirm?: string | null };

export async function createRow(
  table: string, cells: Record<string, CellValue | LinkDelta>, id?: string, o?: SaveOptions
): Promise<ErpResult<SavedRow>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_create_row', {
    p_table: table, p_id: id ?? null, p_cells: json(cells), p_client_op: o?.clientOp ?? op(), p_confirm: o?.confirm ?? null,
  }));
}

/** A `null` cell value clears it. A link key takes a full id list (owner side) or a `LinkDelta` (reverse side). */
export async function saveRow(
  id: string, baseVersion: number, schemaVersion: number, cells: Record<string, CellValue | LinkDelta | null>,
  o?: SaveOptions
): Promise<ErpResult<SavedRow>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_row', {
    p_row: id, p_base_version: baseVersion, p_schema_version: schemaVersion, p_cells: json(cells),
    p_client_op: o?.clientOp ?? op(), p_confirm: o?.confirm ?? null,
  }));
}

export async function deleteRows(ids: string[]): Promise<ErpResult<number>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_delete_rows', { p_ids: ids, p_client_op: op() }));
}

/** Not named `use…`: the hooks lint rule would read it as a hook. */
export async function applyTodayRate(row: string, field: string, baseVersion: number): Promise<ErpResult<ErpRow>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_use_today_rate', { p_row: row, p_field: field, p_base_version: baseVersion }));
}

export async function saveGridPrefs(table: string, prefs: GridPrefs): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_grid_prefs', { p_table: table, p: json(prefs) }));
}

/** Picker for a link field: `linkedOnly` lists the rows already linked to `row`. */
export async function erpLinkOptions(
  field: string, search: string, offset: number, row?: string, linkedOnly?: boolean
): Promise<ErpResult<{ rows: LinkOption[]; more: boolean }>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_link_options', {
    p_field: field, p_search: search, p_offset: offset, p_limit: linkedOnly ? 50 : 20,
    p_row: row ?? null, p_linked_only: linkedOnly ?? false,
  }));
}

/** What links to these rows, shown before a delete. */
export async function erpRowLinks(ids: string[]): Promise<ErpResult<RowLinks>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_row_links', { p_ids: ids }));
}

export async function saveForm(p: FormInput): Promise<ErpResult<ErpFormDef>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_form', { p: json({ client_op: op(), ...p }) }));
}

export async function retireForm(id: string, active: boolean): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_retire_form', { p_id: id, p_active: active }));
}

export async function listForms(tableId: string): Promise<ErpResult<ErpFormDef[]>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_forms', { p_table: tableId }));
}

export async function loadForm(formId: string): Promise<ErpResult<ErpForm>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_form', { p_form: formId }));
}

/** `clientOp` is chosen by the caller and kept across a retry of the same attempt. */
export async function submitForm(a: {
  formId: string; formVersion: number; schemaVersion: number; cells: Record<string, CellValue | LinkDelta | null>;
  rowId?: string | null; baseVersion?: number | null; clientOp: string; newRows?: NewRowInput[];
  confirm?: string | null;
}): Promise<ErpResult<SubmitResult>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_submit_form', {
    p_form: a.formId, p_form_version: a.formVersion, p_schema_version: a.schemaVersion, p_cells: json(a.cells),
    p_row: a.rowId ?? null, p_base_version: a.baseVersion ?? null, p_client_op: a.clientOp,
    p_new: a.newRows && a.newRows.length ? json(a.newRows) : null, p_confirm: a.confirm ?? null,
  }));
}

export async function formRows(
  formId: string, search: string, offset: number
): Promise<ErpResult<{ rows: FormRowOption[]; total: number }>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_form_rows', {
    p_form: formId, p_search: search, p_offset: offset, p_limit: 20,
  }));
}

export async function myRows(
  tableId: string | null, search: string, offset: number
): Promise<ErpResult<{ rows: MyRow[]; total: number }>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_my_rows', {
    p_table: tableId, p_search: search, p_offset: offset, p_limit: 50,
  }));
}

/** The rules of one table, by position (builders). */
export async function listAutomations(tableId: string): Promise<ErpResult<Automation[]>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_automations', { p_table: tableId }));
}

export async function saveAutomation(p: AutomationInput): Promise<ErpResult<Automation>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_automation', { p: json({ client_op: op(), ...p }) }));
}

export async function retireAutomation(id: string, active: boolean): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_retire_automation', { p_id: id, p_active: active }));
}

/** Who can use a form: everyone with Form access, or only `roles`. Does not change the form's version. */
export async function setFormAccess(formId: string, restricted: boolean, roles: string[]): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_set_form_access', { p_form: formId, p_restricted: restricted, p_roles: roles }));
}

export async function saveTableWork(tableId: string, work: TableWork): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_table_work', { p_table: tableId, p: json(work) }));
}

/** Rows assigned to the caller that are not finished, most urgent first. */
/** The caller's open work: assigned (default) or added by them (`created`), optionally one quick filter. */
export async function erpWork(
  offset: number, limit: number, only: WorkFilter | null = null, created = false,
): Promise<ErpResult<WorkList>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_work',
    { p_offset: offset, p_limit: limit, p_only: only ?? undefined, p_created: created }));
}

/** Remembered screen choices (tiles / list, open phone sections). Sections merge on the server. */
export async function saveUiPrefs(p: UiPrefs): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_ui_prefs', { p: json(p) }));
}

export async function saveView(p: ViewInput): Promise<ErpResult<ErpView>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_save_view', { p: json(p) }));
}

export async function deleteView(id: string): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_delete_view', { p_id: id }));
}

/** The five newest runs of one rule (builders only). */
export async function automationRuns(id: string): Promise<ErpResult<AutomationRun[]>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_automation_runs', { p_id: id }));
}

/** Marks the caller's own assignment as seen. Never call it under View as: the write is refused. */
export async function erpSeen(rowId: string): Promise<ErpResult<null>> {
  const c = await requireCaller();
  if (!c.ok) return denied;
  return done(await c.supabase.rpc('app_erp_seen', { p_row: rowId }));
}
