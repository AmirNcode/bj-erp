// ERP tables engine (FR-102) — JSON shapes of the app_erp_* functions.
// Spec: docs/specs/2026-12-01-erp-tables-core-design.md. Written by the lead; implementers import, never edit.

export type FieldType = 'text' | 'long_text' | 'number' | 'money' | 'currency' | 'date'
  | 'single_select' | 'multi_select' | 'checkbox' | 'person' | 'auto_number';
export type OptionColor = 'gray' | 'blue' | 'green' | 'yellow' | 'orange' | 'red' | 'purple';
export type ListOption = { id: string; name_fa: string; name_en: string | null; color: OptionColor; active: boolean };
export type FieldConfig = { decimals?: number; currency_field_id?: string; show_rial?: boolean; options?: ListOption[] };
/** Non-builders get retired fields only as {id, name_fa, name_en, type, active:false} (A7): read config / position only when active. */
export type ErpField = { id: string; table_id: string; type: FieldType; name_fa: string; name_en: string | null;
  config: FieldConfig; position: number; active: boolean };
export type CurrencyCell = { c: string; r: number | null };
export type CellValue = string | number | boolean | string[] | CurrencyCell;
export type Cells = Record<string, CellValue>;
export type Person = { id: string; full_name: string; active: boolean };
export type ErpRow = { id: string; version: number; auto_no: number | null; cells: Cells;
  rial?: Record<string, string>; created_at: string; created_by: string | null; updated_at: string; updated_by: string | null };
export type RowsPage = { rows: ErpRow[]; total: number; people: Record<string, Person> };
export type RowDetail = { row: ErpRow; people: Record<string, Person> };
export type Access = 'view' | 'edit';
export type ErpModule = { id: string; name_fa: string; name_en: string | null; position: number; retired: boolean };
export type ErpTableSummary = { id: string; module_id: string; name_fa: string; name_en: string | null; position: number;
  retired: boolean; access: Access };
export type SortKey = { field: string; dir: 'asc' | 'desc' };          // field = field id
export type FilterOp = 'contains' | 'not_contains' | 'is' | 'is_not' | 'empty' | 'not_empty'
  | 'eq' | 'ne' | 'lt' | 'lte' | 'gt' | 'gte' | 'before' | 'after' | 'on_or_before' | 'on_or_after'
  | 'any_of' | 'none_of' | 'all_of' | 'checked' | 'not_checked' | 'me';
export type FilterCond = { field: string; op: FilterOp; value?: string | number | string[] };
export type RowFilter = { mode: 'and' | 'or'; conds: FilterCond[] };
export type RowQuery = { sort: SortKey[]; filter: RowFilter; search: string; offset: number; limit: number };
export type GridPrefs = { sort: SortKey[]; filter: RowFilter; hidden: string[]; widths: Record<string, number> };
export type ErpTable = ErpTableSummary & { primary_field_id: string; schema_version: number; fields: ErpField[];
  prefs: GridPrefs; build: boolean };
export type ErpCurrency = { id: string; iso_code: string; name_fa: string; name_en: string | null; symbol: string | null;
  decimals: number; general_rate: string | null; rate_updated_at: string | null; rate_updated_by_name: string | null;
  active: boolean; position: number; used: boolean };
export type ErpBootstrap = { caps: { build: boolean }; me: string; modules: ErpModule[]; tables: ErpTableSummary[];
  currencies: ErpCurrency[] };
export type ErpReason = 'name_required' | 'name_taken' | 'too_long' | 'bad_value' | 'bad_option' | 'bad_currency'
  | 'bad_person' | 'too_many_fields' | 'too_many_options' | 'primary_retire' | 'primary_type' | 'currency_in_use'
  | 'iso_locked' | 'auto_exists' | 'type_unsupported' | 'convert_failed' | 'use_change_type' | 'bad_query' | 'retired';
export type ConflictItem = { field_id: string; value: CellValue | null; actor_name: string; at: string };
export type ErpError = { code: 'not_found' | 'forbidden' | 'invalid' | 'conflict' | 'read_only' | 'unknown';
  reason?: ErpReason | 'cell' | 'schema'; field_id?: string; count?: number; names?: string[]; conflicts?: ConflictItem[] };
export type ErpResult<T> = { ok: true; data: T } | ({ ok: false } & ErpError);
/** create / delete entries carry old = new = null (the line reads "created / deleted the row"). */
export type HistoryEntry = { seq: string; at: string; actor_name: string; op: 'create' | 'update' | 'delete';
  field_id: string | null; old: CellValue | null; new: CellValue | null };
export type TypeChangePreview = { convertible: number; failing_count: number; failing: { row_id: string; value: CellValue }[] };
export type AccessRow = { role_id: string; name: string; erp: boolean; level: Access | null };
export type ModuleInput = { id?: string; name_fa: string; name_en?: string | null; position?: number; client_op?: string };
export type TableInput = { id?: string; module_id: string; name_fa: string; name_en?: string | null; position?: number; client_op?: string };
export type FieldInput = { id?: string; table_id: string; type?: FieldType; name_fa: string; name_en?: string | null;
  config?: FieldConfig; client_op?: string };
export type CurrencyInput = { id?: string; iso_code: string; name_fa: string; name_en?: string | null; symbol?: string | null;
  decimals: number; general_rate?: string | null; position?: number; client_op?: string };
