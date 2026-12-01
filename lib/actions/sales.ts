'use server';

/**
 * FR-94 ERP › Sales. Every read and write goes through the guarded
 * app_sales_* / app_project_* SECURITY DEFINER functions; the tables have no
 * client policies. Permissions are checked in the database (the caller's caps
 * come back from app_sales_bootstrap, live, not from the token).
 */

import { requireCaller } from '@/lib/auth/context';
import { dbErr, type DbErrorResult } from '@/lib/errors/db-error';
import { invalidateAppCache } from '@/lib/cache/invalidate-app';
import type { Json } from '@/lib/supabase/types';
import type { InquiryRow } from '@/lib/sales/inquiry';
import type { LedgerRow } from '@/lib/sales/ledger';
import type {
  ActivityFilters, ActivityPage, AddedCustomer, Bootstrap, City, ContactTitle, ContractorCategory, CustomerKind, HistoryRow, CustomerImportBatch, CustomerImportCells, CustomerImportPreview,
  CustomerImportRequest, CustomerImportResult, CustomerInput, CustomerLists, CustomerProfile, DuplicateCustomer, CustomerDetail, CustomerFilters, CustomerSummary, NameAlias, PersonToMatch, SalesMetrics, SalesReport, DeadlineRow, ImportResult, InquiryImportResult, PriceHistoryRow, RecordDetail,
  FieldRowInput, FieldSaveResult, Product, RecordFilters, RecordNumbers, RecordPage, SimilarCustomer,
} from '@/lib/sales/types';

type Read<T> = { ok: true; data: T } | DbErrorResult;
type Write = { ok: true; id?: string } | DbErrorResult;
type Patch = Record<string, unknown>;

const json = (value: unknown) => value as Json;

export async function getSalesBootstrap(): Promise<Read<Bootstrap>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_bootstrap');
  if (error) return dbErr(error.message);
  return { ok: true, data: data as unknown as Bootstrap };
}

/** One page of the records list, filtered in the database (§16.4: the list can hold 10k+ records). */
export async function listSalesRecordsPage(filters: RecordFilters = {}): Promise<Read<RecordPage>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const p = Object.fromEntries(Object.entries(filters).filter(([, v]) => v !== undefined && v !== ''));
  const { data, error } = await c.supabase.rpc('app_sales_list_page', { p: json(p) });
  if (error) return dbErr(error.message);
  return { ok: true, data: data as unknown as RecordPage };
}

/** The Customers tab: one row per customer with its figures (§16.7). */
export async function listSalesCustomers(filters: CustomerFilters = {}): Promise<Read<CustomerSummary[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const p = Object.fromEntries(Object.entries(filters).filter(([, v]) => v !== undefined && v !== ''));
  const { data, error } = await c.supabase.rpc('app_sales_customers', { p: json(p) });
  if (error) return dbErr(error.message);
  return { ok: true, data: (data ?? []) as unknown as CustomerSummary[] };
}

export async function getSalesCustomer(id: string): Promise<Read<CustomerDetail>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_customer', { p_id: id });
  if (error) return dbErr(error.message);
  return { ok: true, data: data as unknown as CustomerDetail };
}

export async function renameSalesCustomer(id: string, name: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_rename_customer', { p_id: id, p_name: name });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id };
}

/** Moves every record of `fromId` to `intoId` and removes `fromId`. */
export async function mergeSalesCustomers(fromId: string, intoId: string): Promise<Read<{ moved: number }>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_merge_customers', { p_from: fromId, p_into: intoId });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, data: data as unknown as { moved: number } };
}

/**
 * Figure strip (§16.8): all customers, or one when `customerId` is set. Year starts are
 * Gregorian ISO dates of 1 Farvardin this year and last year, computed by the caller.
 */
export async function getSalesMetrics(
  customerId: string | null, yearStart: string, prevYearStart: string, filters: CustomerFilters = {}
): Promise<Read<SalesMetrics>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const p = Object.fromEntries(Object.entries(filters).filter(([, v]) => v !== undefined && v !== ''));
  const { data, error } = await c.supabase.rpc('app_sales_metrics', {
    p_customer: customerId, p_year_start: yearStart, p_prev_year_start: prevYearStart, p: json(p),
  });
  if (error) return dbErr(error.message);
  return { ok: true, data: data as unknown as SalesMetrics };
}

/** In-charge names kept as text (optionally only on records `batchId` wrote), with any saved match. */
export async function listSalesPeopleToMatch(batchId: string | null): Promise<Read<PersonToMatch[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_people_to_match', { p_batch: batchId });
  if (error) return dbErr(error.message);
  return { ok: true, data: (data ?? []) as unknown as PersonToMatch[] };
}

/** Matches an in-charge name to an employee on every record (null: removes the match). */
export async function matchSalesPerson(name: string, profileId: string | null): Promise<Read<{ updated: number }>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_match_person', { p_name: name, p_profile: profileId });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, data: data as unknown as { updated: number } };
}

export async function listSalesAliases(): Promise<Read<NameAlias[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_aliases');
  if (error) return dbErr(error.message);
  return { ok: true, data: (data ?? []) as unknown as NameAlias[] };
}

/** Forgets a saved spelling → customer or name → employee match (records keep their values). */
export async function removeSalesAlias(id: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_remove_alias', { p_id: id });
  if (error) return dbErr(error.message);
  return { ok: true, id };
}

/** Reports page figures, aggregated in the database (§16.4). */
export async function getSalesReport(): Promise<Read<SalesReport>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_report');
  if (error) return dbErr(error.message);
  return { ok: true, data: data as unknown as SalesReport };
}

/** Record numbers by origin, for the import previews (sales_settings holders). */
export async function listSalesRecordNumbers(): Promise<Read<RecordNumbers>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_record_numbers');
  if (error) return dbErr(error.message);
  return { ok: true, data: data as unknown as RecordNumbers };
}

/** Adds a customer picked as "Create …" in the lookup; an existing name key returns that one. */
export async function addSalesCustomer(name: string, kind: CustomerKind | null): Promise<Read<AddedCustomer>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_add_customer', { p: json({ name, kind }) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, data: data as unknown as AddedCustomer };
}

/** Existing customers that are probably the same company as `name` (top 5). */
export async function findSimilarSalesCustomers(name: string): Promise<Read<SimilarCustomer[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_similar_customers', { p_name: name });
  if (error) return dbErr(error.message);
  return { ok: true, data: (data ?? []) as unknown as SimilarCustomer[] };
}

// ───────────────────────────────────────────── FR-98 customer registry

/** A save refused because another customer already uses the name; `duplicate` names it. */
type Saved<T> = { ok: true; data: T } | (DbErrorResult & { duplicate?: DuplicateCustomer });

async function duplicateOr(error: { message: string; hint?: string | null }): Promise<DbErrorResult & { duplicate?: DuplicateCustomer }> {
  const out = await dbErr(error.message);
  if (error.message === 'sales: duplicate name' && error.hint) {
    try {
      const d = JSON.parse(error.hint) as DuplicateCustomer;
      if (d && typeof d.id === 'string') return { ...out, duplicate: d };
    } catch { /* not JSON: the plain error is enough */ }
  }
  return out;
}

/** Provinces, cities and contractor categories for the customer form (inactive ones only for settings). */
export async function getCustomerLists(): Promise<Read<CustomerLists>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_customer_lists');
  if (error) return dbErr(error.message);
  return { ok: true, data: data as unknown as CustomerLists };
}

/** Create (id null) or update a customer with its whole contact book. */
export async function saveSalesCustomer(id: string | null, input: CustomerInput): Promise<Saved<CustomerProfile>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_customer', { p_id: id, p: json(input) });
  if (error) return duplicateOr(error);
  invalidateAppCache();
  return { ok: true, data: data as unknown as CustomerProfile };
}

/** Create a category (picker "Create …") or edit one (Settings). */
export async function saveSalesCategory(patch: { id?: string; name_fa: string; name_en?: string | null; active?: boolean; position?: number }): Promise<Saved<ContractorCategory>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_category', { p: json(patch) });
  if (error) return duplicateOr(error);
  invalidateAppCache();
  return { ok: true, data: data as unknown as ContractorCategory };
}

/** Create a city in a province (picker "Create …") or edit one (Settings). */
export async function saveSalesCity(patch: { id?: string; province_code?: string; name_fa: string; name_en?: string | null; active?: boolean }): Promise<Saved<City>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_city', { p: json(patch) });
  if (error) return duplicateOr(error);
  invalidateAppCache();
  return { ok: true, data: data as unknown as City };
}

/** Create a key-person title (Settings) or edit one; a taken name returns the duplicate error. */
export async function saveContactTitle(input: { id?: string; name_fa: string; name_en?: string | null; active?: boolean; position?: number }): Promise<Saved<ContactTitle>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_title', { p: json(input) });
  if (error) return duplicateOr(error);
  invalidateAppCache();
  return { ok: true, data: data as unknown as ContactTitle };
}

// ───────────────────────────────────────────── FR-99 history

/** Rows of the history readers carry no `entity` / `entity_id` of their own on some versions: fill them. */
const asHistory = (rows: unknown, entity: 'customer' | 'product', id: string): HistoryRow[] =>
  ((rows ?? []) as Partial<HistoryRow>[]).map((r) => ({
    ...r, entity, entity_id: r.entity_id ?? id,
  })) as HistoryRow[];

/** A customer's history (and, merged in, that of the customers merged into it), newest first. */
export async function getCustomerHistory(id: string): Promise<Read<HistoryRow[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_customer_history', { p_id: id });
  if (error) return dbErr(error.message);
  return { ok: true, data: asHistory(data, 'customer', id) };
}

export async function getProductHistory(id: string): Promise<Read<HistoryRow[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_product_history', { p_id: id });
  if (error) return dbErr(error.message);
  return { ok: true, data: asHistory(data, 'product', id) };
}

/** One page (50) of the Sales › Activity page (`sales_activity` holders). */
export async function listSalesActivity(f: ActivityFilters = {}): Promise<Read<ActivityPage>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const p = Object.fromEntries(Object.entries(f).filter(([, v]) => v !== undefined && v !== ''));
  const { data, error } = await c.supabase.rpc('app_sales_activity', { p: json(p) });
  if (error) return dbErr(error.message);
  return { ok: true, data: data as unknown as ActivityPage };
}

/** The Activity page's person filter: people with any Sales permission at edit level (`sales_activity` holders). */
export async function listSalesActivityPeople(): Promise<Read<{ id: string; name: string }[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_activity_people');
  if (error) return dbErr(error.message);
  return { ok: true, data: (data ?? []) as unknown as { id: string; name: string }[] };
}

export async function previewCustomerImport(rows: CustomerImportCells[]): Promise<Read<CustomerImportPreview>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_customer_import_preview', { p_rows: json(rows) });
  if (error) return dbErr(error.message);
  return { ok: true, data: data as unknown as CustomerImportPreview };
}

export async function importCustomers(request: CustomerImportRequest): Promise<Read<CustomerImportResult>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_customer_import', { p: json(request) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, data: data as unknown as CustomerImportResult };
}

export async function listCustomerImportBatches(): Promise<Read<CustomerImportBatch[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_customer_batches');
  if (error) return dbErr(error.message);
  return { ok: true, data: (data ?? []) as unknown as CustomerImportBatch[] };
}

export async function removeCustomerImportBatch(id: string): Promise<Read<{ removed: number; kept: number }>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_remove_customer_batch', { p_id: id });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, data: data as { removed: number; kept: number } };
}

export async function getSalesRecord(id: string): Promise<Read<RecordDetail>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_record', { p_id: id });
  if (error) return dbErr(error.message);
  return { ok: true, data: data as unknown as RecordDetail };
}

export async function listSalesDeadlines(includeDone = false): Promise<Read<DeadlineRow[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_deadlines', { p_include_done: includeDone });
  if (error) return dbErr(error.message);
  return { ok: true, data: (data ?? []) as unknown as DeadlineRow[] };
}

/** A typed record or item number → where it lives; `null` data when nothing matches. */
export async function findSalesNode(code: string): Promise<Read<{ rfp_id: string; node_id: string | null } | null>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_find_node', { p_code: code.slice(0, 80) });
  if (error) return dbErr(error.message);
  return { ok: true, data: (data ?? null) as { rfp_id: string; node_id: string | null } | null };
}

export async function getPriceHistory(query: string): Promise<Read<PriceHistoryRow[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_price_history', { p_q: query.slice(0, 200) });
  if (error) return dbErr(error.message);
  return { ok: true, data: (data ?? []) as unknown as PriceHistoryRow[] };
}

/** Create (`id` null; `patch.flow_kind`, optional `patch.record_no`) or edit a record. */
export async function saveSalesRecord(id: string | null, patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_record', { p_id: id, p: json(patch) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id: data as string };
}

/** Submit one stage page: only the changed fields, logged with the stage they were made on. */
export async function saveSalesStagePage(id: string, stageId: string, patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_save_record', { p_id: id, p: json(patch), p_stage: stageId });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id };
}

export async function moveSalesStage(
  id: string, stageId: string, ownerId: string | null, note: string, submit: Patch | null
): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_move_stage', {
    p_id: id, p_stage: stageId, p_owner: ownerId, p_note: note || null, p_submit: submit ? json(submit) : null,
  });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function decideSalesBid(id: string, bid: boolean, reason: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_decide', { p_id: id, p_bid: bid, p_reason: reason || null });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

/** Admin only (FR-94 record removal): move a record to its flow's Archived stage. */
export async function archiveSalesRecord(id: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_archive', { p_id: id });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

/** Admin only: soft-delete a record (hidden everywhere, restorable). */
export async function deleteSalesRecord(id: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_delete_record', { p_id: id });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

/** Admin only: bring a deleted record back in the stage it had. */
export async function restoreSalesRecord(id: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_restore_record', { p_id: id });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function setSalesResult(
  id: string, result: 'won' | 'lost' | 'cancelled', details: { winning_bid?: number | null; winner_name?: string; reason?: string }
): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_result', { p_id: id, p_result: result, p: json(details) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function addSalesComment(id: string, text: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_comment', { p_id: id, p_text: text });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function saveSalesBond(rfpId: string, id: string | null, patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_bond', { p_rfp: rfpId, p_id: id, p: json(patch) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id: data as string };
}

export async function deleteSalesBond(id: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_delete_bond', { p_id: id });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function saveSalesPayment(rfpId: string, id: string | null, patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_payment', { p_rfp: rfpId, p_id: id, p: json(patch) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id: data as string };
}

export async function deleteSalesPayment(id: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_delete_payment', { p_id: id });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function saveSalesDeadline(rfpId: string, id: string | null, patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_deadline', { p_rfp: rfpId, p_id: id, p: json(patch) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id: data as string };
}

export async function setSalesDeadlineDone(id: string, done: boolean): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_set_deadline_done', { p_id: id, p_done: done });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function deleteSalesDeadline(id: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_delete_deadline', { p_id: id });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function saveSalesDocument(rfpId: string, id: string | null, patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_document', { p_rfp: rfpId, p_id: id, p: json(patch) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id: data as string };
}

export async function deleteSalesDocument(id: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_delete_document', { p_id: id });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

/** Add (`id` null; `parentId` null = a top-level item) or edit an item row. The number is assigned by the database. */
export async function saveProjectNode(
  rfpId: string, id: string | null, parentId: string | null, patch: Patch
): Promise<{ ok: true; id: string; code: string } | DbErrorResult> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_project_save_node', {
    p_rfp: rfpId, p_id: id, p_parent: parentId, p: json(patch),
  });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  const out = data as { id: string; code: string };
  return { ok: true, id: out.id, code: out.code };
}

export async function deleteProjectNode(id: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_project_delete_node', { p_id: id });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function setProjectColumns(rfpId: string, columns: Record<string, string[]>): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_project_set_columns', { p_rfp: rfpId, p_columns: json(columns) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function setSalesItemPrice(nodeId: string, price: number | null): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_set_item_price', { p_node: nodeId, p_price: price });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function saveSalesField(id: string | null, patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_field', { p_id: id, p: json(patch) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id: data as string };
}

/** FR-100: save the Record fields table (or an Excel import) in one all-or-nothing call. */
export async function saveSalesFields(rows: FieldRowInput[], viaImport = false): Promise<Read<FieldSaveResult>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_fields', { p_rows: json(rows), p_import: viaImport });
  if (error) return dbErr(error.message);
  const result = data as unknown as FieldSaveResult;
  if (result.ok) invalidateAppCache();
  return { ok: true, data: result };
}

export async function saveSalesStage(id: string | null, flowId: string | null, patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_stage', { p_id: id, p_flow: flowId, p: json(patch) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id: data as string };
}

export async function orderSalesStages(flowId: string, ids: string[]): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_order_stages', { p_flow: flowId, p_ids: ids });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function saveSalesCurrency(code: string, patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_save_currency', { p_code: code, p: json(patch) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function deleteSalesCurrency(code: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_delete_currency', { p_code: code });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function listSalesProducts(): Promise<Read<Product[]>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_products');
  if (error) return dbErr(error.message);
  return { ok: true, data: (data ?? []) as unknown as Product[] };
}

/** Add (`id` null) or edit a product; `fields` (when sent) replaces its column list. */
export async function saveSalesProduct(id: string | null, patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_product', { p_id: id, p: json(patch) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id: data as string };
}

/** A column typed into a product's table: `field` in the product patch is `new:<index>` into this list. */
export type NewProductColumn = { label_fa: string; label_en: string; type: string; options?: string[] };

/**
 * Save a product together with the item columns first typed on its page: each new column joins
 * the company's item column library (`app_sales_save_field`), then the product is saved with the
 * new keys in place of their `new:<index>` placeholders. `id` null creates the product.
 */
export async function saveSalesProductWithColumns(
  id: string | null, patch: Patch & { fields: { field: string; default: unknown }[] }, columns: NewProductColumn[],
): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const keys: string[] = [];
  if (columns.length > 0) {
    const load = async () => {
      const boot = await c.supabase.rpc('app_sales_bootstrap');
      return boot.error ? null : (boot.data as unknown as Bootstrap).fields.filter((d) => d.entity === 'item' && d.active);
    };
    // A column already in the library under this name (e.g. made by an earlier save whose product
    // step failed) is reused, so retrying a failed save never makes a second column.
    const norm = (s: string) => s.trim().replace(/\s+/g, ' ').toLocaleLowerCase();
    const before = await load();
    if (!before) return dbErr('sales: not found');
    const made: { i: number; id: string }[] = [];
    for (const [i, col] of columns.entries()) {
      const same = before.find((d) => d.type === col.type
        && [d.label_fa, d.label_en].some((n) => norm(n) === norm(col.label_fa) || norm(n) === norm(col.label_en))
        && (col.options ?? []).every((o) => d.options.includes(o)));
      if (same) { keys[i] = same.key; continue; }
      const r = await c.supabase.rpc('app_sales_save_field', { p_id: null, p: json({ entity: 'item', ...col }) });
      if (r.error) return dbErr(r.error.message);
      made.push({ i, id: r.data as string });
    }
    if (made.length > 0) {
      invalidateAppCache(); // the new columns stay even if the product step below fails
      const defs = await load();
      if (!defs) return dbErr('sales: not found');
      for (const { i, id: fid } of made) {
        const key = defs.find((d) => d.id === fid)?.key;
        if (!key) return dbErr('sales: not found');
        keys[i] = key;
      }
    }
  }
  const fields = patch.fields.map((f) => {
    const m = /^new:(\d+)$/.exec(f.field);
    return m ? { ...f, field: keys[Number(m[1])] } : f;
  });
  if (fields.some((f) => !f.field)) return dbErr('sales: invalid input');
  const { data, error } = await c.supabase.rpc('app_sales_save_product', { p_id: id, p: json({ ...patch, fields }) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id: data as string };
}

export async function deleteSalesProduct(id: string): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_delete_product', { p_id: id });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

export async function saveSalesSettings(patch: Patch): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_sales_save_settings', { p: json(patch) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true };
}

/** Most rows one import call carries (next.config.ts raises the action body limit for it). */
const IMPORT_MAX_ROWS = 3000;

/**
 * Import ledger rows parsed in the browser (lib/sales/ledger.ts); the database
 * function checks every row again. `fields`: extra headers to keep as record
 * fields. `people`: ledger in-charge name → employee id, chosen in the preview.
 */
export async function importSalesLedger(
  fileName: string, rows: LedgerRow[], fields: string[], people: Record<string, string>
): Promise<Read<ImportResult>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  if (!Array.isArray(rows) || rows.length === 0 || rows.length > IMPORT_MAX_ROWS) return dbErr('sales: invalid input');
  const { data, error } = await c.supabase.rpc('app_sales_import', {
    p_file: fileName, p_rows: json(rows), p_fields: json(fields), p_people: json(people),
  });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, data: data as unknown as ImportResult };
}

const INQUIRY_CHUNK_MAX = 2000;

/**
 * One part of an inquiry-register import (spec §16): the browser sends the file in
 * parts under one batch. `batchId` null starts the batch; `last` closes it.
 */
export async function importSalesInquiries(
  batchId: string | null, fileName: string, rows: InquiryRow[], people: Record<string, string>,
  cutoff: string, last: boolean
): Promise<Read<InquiryImportResult>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  if (!Array.isArray(rows) || rows.length > INQUIRY_CHUNK_MAX || !/^\d{4}-\d{2}-\d{2}$/.test(cutoff)) {
    return dbErr('sales: invalid input');
  }
  const { data, error } = await c.supabase.rpc('app_sales_import_inquiries', {
    p_batch: batchId, p_file: fileName, p_rows: json(rows), p_people: json(people), p_cutoff: cutoff, p_last: last,
  });
  if (error) return dbErr(error.message);
  if (last) invalidateAppCache();
  return { ok: true, data: data as unknown as InquiryImportResult };
}

export async function removeSalesBatch(batchId: string): Promise<Read<{ deleted: number; kept: number }>> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_remove_batch', { p_batch: batchId });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, data: data as { deleted: number; kept: number } };
}

/**
 * Engineering adds a column while filling the Items table: the column joins the
 * company's column library and is shown at once at this depth of this record.
 * `columns`: the record's per-depth columns as they should be without the new one.
 */
export async function createItemColumn(
  rfpId: string, depth: number, columns: Record<string, string[]>,
  field: { label_fa: string; label_en: string; type: string }
): Promise<Write> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const made = await c.supabase.rpc('app_sales_save_field', { p_id: null, p: json({ entity: 'item', ...field }) });
  if (made.error) return dbErr(made.error.message);
  const boot = await c.supabase.rpc('app_sales_bootstrap');
  if (boot.error) return dbErr(boot.error.message);
  const key = (boot.data as unknown as Bootstrap).fields.find((f) => f.id === made.data)?.key;
  if (!key) return dbErr('sales: not found');
  const next = { ...columns, [String(depth)]: [...(columns[String(depth)] ?? []), key] };
  const { error } = await c.supabase.rpc('app_project_set_columns', { p_rfp: rfpId, p_columns: json(next) });
  if (error) return dbErr(error.message);
  invalidateAppCache();
  return { ok: true, id: made.data as string };
}
