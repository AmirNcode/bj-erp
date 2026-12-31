// ERP tables engine (FR-102) — JSON shapes of the app_erp_* functions.
// Spec: docs/specs/2026-12-01-erp-tables-core-design.md. Written by the lead; implementers import, never edit.

export type FieldType = 'text' | 'long_text' | 'number' | 'money' | 'currency' | 'date'
  | 'single_select' | 'multi_select' | 'checkbox' | 'person' | 'auto_number' | 'link' | 'lookup' | 'rollup' | 'formula'
  | 'email' | 'url' | 'phone' | 'percent' | 'duration' | 'rating'
  | 'province' | 'city' | 'names'
  | 'created_at' | 'created_by' | 'updated_at' | 'updated_by';
/** Columns the system fills from the row itself; one of each per table, never written. */
export const AUTOMATIC_TYPES = ['created_at', 'created_by', 'updated_at', 'updated_by'] as const;
export const isAutomatic = (t: FieldType): boolean => (AUTOMATIC_TYPES as readonly string[]).includes(t);
export type RollupFn = 'count' | 'count_filled' | 'sum' | 'avg' | 'min' | 'max';
export type OptionColor = 'gray' | 'blue' | 'green' | 'yellow' | 'orange' | 'red' | 'purple';
export type ListOption = { id: string; name_fa: string; name_en: string | null; color: OptionColor; active: boolean };
export type FieldConfig = { decimals?: number;
  /** rating: highest rating (3..10). auto_number: `next_number` sets the counter, `start_number` numbers existing rows (sent, never stored). */
  max?: number; next_number?: number; start_number?: number; currency_field_id?: string; show_rial?: boolean; options?: ListOption[];
  // person: `multiple` = "Allow several people", `assign` = "Counts as assignment"
  assign?: boolean;
  /** single_select: option id; multi_select: option ids; checkbox: true. Absent = no default. */
  default?: string | string[] | boolean;
  /** city: the Province field of the same table it follows. */
  province_field_id?: string;
  // link
  target_table_id?: string; reverse_field_id?: string; multiple?: boolean; owner?: boolean;
  // lookup + rollup
  link_field_id?: string; target_field_id?: string;
  // rollup
  fn?: RollupFn; condition?: RowFilter;
  // formula (kind / reads / currency_field_id derived by SQL; the client sends only ast, decimals, show_rial)
  ast?: FormulaNode; kind?: FormulaKind; reads?: string[] };
/** Non-builders get retired fields only as {id, name_fa, name_en, type, active:false} (A7): read config / position only when active. */
export type ErpField = { id: string; table_id: string; type: FieldType; name_fa: string | null; name_en: string;
  config: FieldConfig; position: number; active: boolean };
export type CurrencyCell = { c: string; r: number | null };
/** Name list cell (FR-105): `id` is a uuid made with `newId()`, stored lower-case. */
export type NameItem = { id: string; text: string };
export type CellValue = string | number | boolean | string[] | CurrencyCell | NameItem[];
export type Cells = Record<string, CellValue>;
export type Person = { id: string; full_name: string; active: boolean };
/** Raw primary cell of a linked row; `auto_no` set when the target primary is auto-number. */
export type LinkRef = { id: string; p: CellValue | null; auto_no?: number | null };
export type LinkValue = { rows: LinkRef[]; total: number };
export type LookupItem = { row: string; v: CellValue; c?: string | null; rial?: string };
export type MoneyRollup = { subtotals: { c: string | null; amount: number }[]; rial: string | null; missing_rate: boolean };
export type ComputedValue = LinkValue | LookupItem[] | number | string | MoneyRollup | FormulaMoney | NameStatus;
/** computed[namesFieldId]: rows each name created; a name without rows is absent. Locked = any entry. */
export type NameStatus = Record<string, { row: string; table_id: string; deleted: boolean }[]>;
export type FormulaFn = 'TODAY' | 'DAYS' | 'WORKDAYS' | 'ROUND' | 'ABS' | 'MIN' | 'MAX';
export type FormulaNode =
  | { n: string } | { f: string } | { op: '+' | '-' | '*' | '/'; a: FormulaNode; b: FormulaNode }
  | { neg: FormulaNode } | { fn: FormulaFn; args: FormulaNode[] };
export type FormulaKind = 'number' | 'money' | 'date';
/** computed[formulaFieldId]: number kind → number; date → 'YYYY-MM-DD'; money → FormulaMoney. Key absent = empty. */
export type FormulaMoney = { v: number; c: string | null; rial?: string };
/** Reverse-side link save value and reverse-side log entry: both keys always present. */
export type LinkDelta = { added: string[]; removed: string[] };
export type ErpRow = { id: string; version: number; auto_no: number | null; cells: Cells;
  rial?: Record<string, string>; computed?: Record<string, ComputedValue>;
  created_at: string; created_by: string | null; updated_at: string; updated_by: string | null;
  /** Made by an automation: `created_by` caused it but the row is not "mine" (FR-105 A14). */
  by_rule?: true };
export type RowsPage = { rows: ErpRow[]; total: number; people: Record<string, Person>;
  /** field id → {currency id or "": sum}; present only when asked for. */
  totals?: Record<string, Record<string, number>>;
  /** Group counts; v null = empty. Present only when asked for. */
  groups?: { v: string | null; n: number }[] };
export type Access = 'view' | 'form' | 'edit';
export type ErpModule = { id: string; name_fa: string | null; name_en: string; position: number; retired: boolean };
export type ErpTableSummary = { id: string; module_id: string; name_fa: string | null; name_en: string; position: number;
  retired: boolean; access: Access;
  /** Bootstrap only: live rows, active forms, active automations (builders; null for others). */
  counts?: { rows: number; forms: number; automations: number | null } };
export type SortKey = { field: string; dir: 'asc' | 'desc' };          // field = field id
export type FilterOp = 'contains' | 'not_contains' | 'is' | 'is_not' | 'empty' | 'not_empty'
  | 'eq' | 'ne' | 'lt' | 'lte' | 'gt' | 'gte' | 'before' | 'after' | 'on_or_before' | 'on_or_after'
  | 'any_of' | 'none_of' | 'all_of' | 'checked' | 'not_checked' | 'me';
export type FilterCond = { field: string; op: FilterOp; value?: string | number | string[] };
export type RowFilter = { mode: 'and' | 'or'; conds: FilterCond[] };
export type RowQuery = { sort: SortKey[]; filter: RowFilter; search: string; offset: number; limit: number;
  /** Month or undated rows, ANDed with the entire user filter. */
  calendar?: RowFilter;
  /** Fields summed over the whole filtered set (number, money, percent, duration, rating). */
  totals?: string[];
  /** Field counted per value over the filtered set (Group view). */
  group?: string | null };
export type ViewKind = 'grid' | 'group' | 'calendar';
export type GridPrefs = { sort: SortKey[]; filter: RowFilter; hidden: string[]; widths: Record<string, number>;
  /** Ids of automatic fields the person shows; absent in blobs saved before field types. */
  shown?: string[];
  /** ERP UI redesign: view kind, column order, group field, calendar date field. */
  kind?: ViewKind; order?: string[]; group?: string | null; date?: string | null;
  /** The person's own prefs only: the view they last used, and whether they changed it since. */
  view_id?: string | null; tweaked?: boolean };
/** A saved view (ERP-UI §5.4): shared (builders make them) or the caller's own. */
export type ErpView = { id: string; table_id: string; shared: boolean; name_en: string; name_fa: string | null;
  config: GridPrefs; position: number; updated_at: string };
export type ViewInput = { id?: string; table_id?: string; shared?: boolean; name_en?: string; name_fa?: string | null;
  config?: GridPrefs; position?: number };
/** What the client needs to render values pulled from another table (spec §6.2 `linked`). */
export type LinkedTable = { id: string; module_id: string; name_fa: string | null; name_en: string; retired: boolean;
  primary_field_id: string; fields: ErpField[] };
export type ErpTable = ErpTableSummary & { primary_field_id: string; schema_version: number; fields: ErpField[];
  prefs: GridPrefs; build: boolean; linked: Record<string, LinkedTable>;
  /** Shared views first, then the caller's own (app_erp_table). */
  views?: ErpView[];
  /** Sent by app_erp_table; optional because linkedCtx builds an ErpTable without them. */
  auto_seq?: number; has_rows?: boolean;
  work?: TableWork | null };
export type RowDetail = { row: ErpRow; people: Record<string, Person>;
  table: LinkedTable & { schema_version: number }; can_edit: boolean; linked: Record<string, LinkedTable> };
export type LinkOption = LinkRef & { linked: boolean };
export type RowLinkGroup = { field_id: string; field_name_fa: string | null; field_name_en: string;
  table_id: string; table_name_fa: string | null; table_name_en: string; primary: ErpField; total: number; rows: LinkRef[];
  via: { field_id: string; name_fa: string | null; name_en: string; type: 'lookup' | 'rollup' }[] };
export type RowLinks = Record<string, RowLinkGroup[]>;           // key = id of a row about to be deleted
/** Where a currency's general rate comes from (FR-107): typed, the free-market dollar, or a percent of another entry. */
export type RateSource = 'manual' | 'market' | 'percent';
export type ErpCurrency = { id: string; iso_code: string; name_fa: string; name_en: string | null; symbol: string | null;
  decimals: number; general_rate: string | null; rate_updated_at: string | null; rate_updated_by_name: string | null;
  active: boolean; position: number; used: boolean;
  rate_source: RateSource; rate_base_id: string | null; rate_percent: string | null;
  /** Market, but no reading fresh enough has come since the switch: the old rate still shows. */
  rate_waiting: boolean };
export type FxReason = 'no_source' | 'needs_both' | 'disagree' | 'jump' | 'error';
/** app_erp_fx_status: the last accepted market reading, the last attempt and why it failed. Prices in Rial. */
export type FxStatus = { market: boolean; job: boolean; busy: boolean; rial: string | null; ok_at: string | null;
  tried_at: string | null; nobitex: string | null; wallex: string | null; reason: FxReason | null };
/** app_erp_rates: currency id -> general rate. */
export type RateMap = Record<string, string | null>;
export type ErpBootstrap = { caps: { build: boolean }; me: string; modules: ErpModule[]; tables: ErpTableSummary[];
  currencies: ErpCurrency[]; forms: ErpFormSummary[];
  /** Remembered screen choices (tiles / list, open phone sections). */
  ui?: UiPrefs;
  /** null until the company has a Province or City field. */
  places: Places | null };
export type UiPrefs = { home?: 'tiles' | 'list'; sections?: Record<string, boolean> };
export type Province = { code: string; name_fa: string; name_en: string };
export type City = { id: string; province_code: string; name_fa: string; name_en: string | null; active: boolean };
/** The lists shared with old Sales; hidden cities included (old cells keep their name). */
export type Places = { provinces: Province[]; cities: City[] };
/** New city: province_code + names. Existing: id + names, `active` to hide / show. */
export type CityInput = { id?: string; province_code?: string; name_fa: string; name_en?: string | null; active?: boolean };
export type FormKind = 'create' | 'update';
/** Show the item only when a yes/no field of the form is ticked, or a single list holds one of these options (FR-107). */
export type ShowWhen = { field_id: string; values: true | string[] };
export type FormItem =
  | { t: 'field'; field_id: string; label_fa?: string; label_en?: string; help_fa?: string; help_en?: string; required: boolean;
      new_form?: string; show_when?: ShowWhen }
  | { t: 'heading'; id: string; text_fa: string; text_en?: string };
/** Bootstrap `forms` entry. */
export type ErpFormSummary = { id: string; table_id: string; kind: FormKind; name_fa: string | null; name_en: string;
  position: number; active: boolean };
/** `private.erp_form_json`: returned by app_erp_save_form and app_erp_forms. */
export type ErpFormDef = ErpFormSummary & { intro_fa: string | null; intro_en: string | null; items: FormItem[];
  version: number; created_at: string; created_by: string | null; updated_at: string; updated_by: string | null;
  /** Who can use the form; sent to builders only. */
  access?: { restricted: boolean; roles: string[] } };
/** app_erp_form: the definition plus what the fill page needs. */
export type ErpForm = ErpFormDef & {
  table: { id: string; name_fa: string | null; name_en: string; schema_version: number; access: Access; primary_field_id: string };
  fields: ErpField[]; linked: Record<string, LinkedTable>;
  /** Child create forms of link items with `new_form` (sub-forms), keyed by child form id; absent / {} when none usable. */
  subforms?: Record<string, ErpForm> };
/** One new row of a sub-form submit (`p_new`). */
export type NewRowInput = { id: string; form: string; form_version: number; field: string;
  cells: Record<string, CellValue | LinkDelta | null> };
export type NewRowResult = { id: string; table_id: string; p: CellValue | null; auto_no: number | null };
export type FormInput = { id?: string; table_id?: string; kind?: FormKind; name_fa?: string | null; name_en?: string;
  intro_fa?: string | null; intro_en?: string | null; items?: FormItem[]; position?: number;
  /** The version the builder loaded; required with `items` once the stored form holds a `show_when`. */
  base_version?: number; client_op?: string };
export type FormRowOption = { id: string; p: CellValue | null; auto_no: number | null; updated_at: string;
  /** Added by the caller by hand / assigned to them (the picker's tags); absent before 20261218120000. */
  created?: boolean; assigned?: boolean };
export type MyRow = FormRowOption & { table_id: string; created: boolean; assigned: boolean };
export type ErpReason = 'name_required' | 'name_taken' | 'too_long' | 'bad_value' | 'bad_option' | 'bad_currency'
  | 'bad_person' | 'too_many_fields' | 'too_many_options' | 'primary_retire' | 'primary_type' | 'currency_in_use'
  | 'rate_range' | 'rate_base' | 'rate_followed' | 'rate_market_usd' | 'fx_busy' | 'fx_no_job'
  | 'iso_locked' | 'auto_exists' | 'type_unsupported' | 'convert_failed' | 'use_change_type' | 'bad_query' | 'retired'
  | 'link_single' | 'too_many_links' | 'in_use' | 'link_target'
  | 'person_single' | 'too_many_people' | 'required' | 'bad_item' | 'too_many_forms'
  | 'bad_formula' | 'too_many_new'
  | 'bad_email' | 'bad_url' | 'bad_phone' | 'bad_percent' | 'bad_duration' | 'bad_rating' | 'rating_above_max'
  | 'next_number_low' | 'automatic_column'
  | 'bad_city' | 'city_needs_province' | 'form_needs_province' | 'form_needs_city' | 'province_locked' | 'city_exists'
  | 'too_many_names' | 'name_twice' | 'name_used' | 'automation' | 'row_needs_name'
  | 'rule_trigger' | 'rule_link' | 'rule_link_single' | 'rule_fill' | 'rule_money' | 'rule_chain' | 'rule_default'
  | 'rule_keep' | 'rule_empty'
  | 'too_many_rules' | 'bad_work';
/** Why one row blocks a type change (build.failReason.*). */
export type TypeFailReason = 'bad_email' | 'bad_url' | 'bad_phone' | 'bad_percent' | 'bad_rating' | 'not_number' | 'not_date'
  | 'too_long' | 'no_option' | 'several_options' | 'not_convertible';
export type ConflictItem = { field_id: string; value: CellValue | null; actor_name: string; at: string };
export type ErpError = { code: 'not_found' | 'forbidden' | 'invalid' | 'conflict' | 'confirm' | 'read_only' | 'unknown';
  reason?: ErpReason | 'cell' | 'schema' | 'busy' | 'form' | 'visibility'; field_id?: string; count?: number; max?: number; names?: string[]; conflicts?: ConflictItem[];
  /** Sub-forms: the new row the error is about; link_single: the clashing field (other side) and its names. */
  new_row?: string; clash_field_id?: string; clash_name_fa?: string; clash_name_en?: string;
  /** code `confirm`: what the save would create; repeat it with `plan.token`. */
  plan?: ConfirmPlan;
  /** reason `automation`: the error inside the rule (`names[0]` = the rule) and the field it is about. */
  cause?: ErpError; cause_field?: Named };
export type ErpResult<T> = { ok: true; data: T } | ({ ok: false } & ErpError);
/** create / delete entries carry old = new = null (the line reads "created / deleted the row"). */
/** Link entries: old / new are id arrays (owner side) or a LinkDelta (reverse side); `refs` labels those ids. */
export type HistoryEntry = { seq: string; at: string; actor_name: string; op: 'create' | 'update' | 'delete';
  field_id: string | null; old: CellValue | LinkDelta | null; new: CellValue | LinkDelta | null;
  refs?: Record<string, { p: CellValue | null; auto_no?: number | null; deleted: boolean }>;
  form?: { id: string; name_fa: string | null; name_en: string; active: boolean };
  automation?: { id: string; active: boolean } & Named };
export type TypeChangePreview = { convertible: number; failing_count: number; failing: { row_id: string; value: CellValue; name: string; reason: TypeFailReason }[] };
export type AccessRow = { role_id: string; name: string; erp: boolean; level: Access | null };
export type ModuleInput = { id?: string; name_fa?: string | null; name_en: string; position?: number; client_op?: string };
export type TableInput = { id?: string; module_id: string; name_fa?: string | null; name_en: string; position?: number; client_op?: string };
export type FieldInput = { id?: string; table_id: string; type?: FieldType; name_fa?: string | null; name_en: string;
  config?: FieldConfig; client_op?: string };
export type CurrencyInput = { id?: string; iso_code: string; name_fa: string; name_en?: string | null; symbol?: string | null;
  decimals: number; general_rate?: string | null; rate_source?: RateSource; rate_base_id?: string | null; rate_percent?: string | null;
  position?: number; client_op?: string };

/** app_erp_submit_form result: the row plus the rows its sub-forms created. */
export type SubmitResult = SavedRow & { new_rows?: NewRowResult[] };

// FR-105: automations, assigned work (spec docs/specs/2026-12-15-erp-automations-design.md).
export type Named = { name_fa: string | null; name_en: string };
/** A rule can start when a field is filled in, changes or is cleared (spec §14). */
export type AutoMoment = 'filled' | 'changed' | 'cleared';
/** Single list: option ids or a moment; yes/no: true or false; any other field: a moment. */
export type AutoTrigger = { field_id: string; values: string[] | boolean | AutoMoment };
export type AutoSource = { t: 'field'; field_id: string } | { t: 'fixed'; value: CellValue } | { t: 'actor' }
  | { t: 'today' } | { t: 'name' };
/** `keep` (create rules): the created row follows later changes of the source field, until someone changes it there by hand. */
export type AutoFill = { field_id: string; from: AutoSource[]; keep?: boolean };
export type AutoKind = 'create' | 'fill' | 'update';
/** Create and update rules have target_table_id + link_field_id (a link on the target back to the source); fill rules only fills. */
export type AutoAction = { target_table_id?: string; link_field_id?: string; names_field_id?: string | null; fills: AutoFill[];
  /** Update rules: also change rows their own table calls finished. */
  finished?: boolean };
export type Automation = { id: string; table_id: string; kind: AutoKind; name_fa: string | null; name_en: string;
  trigger: AutoTrigger; action: AutoAction; ask: boolean; active: boolean; version: number; position: number;
  warnings: { k: 'inactive_person'; names: string[] }[];
  /** app_erp_automations: when the rule last did something; null = never. */
  last_run?: string | null;
  /** The people of fixed values, inactive ones included, so the editor can name them. */
  people?: Record<string, Person> };
export type AutomationInput = Partial<Pick<Automation, 'id' | 'name_fa' | 'ask' | 'position'>>
  & Pick<Automation, 'table_id' | 'kind' | 'name_en' | 'trigger' | 'action'> & { client_op?: string };
/** A value left out of a row, or (`finished`) a linked row an update leaves alone. */
export type AutoNote = { k: 'no_option' | 'inactive_person'; field: Named; value: string } | { k: 'finished'; value: string };
/** One rule on one source row. `title` = the source row's own name (may be empty); `names` = the rows to create, or to change (`op: 'update'`). */
export type ConfirmEntry = { op?: 'create' | 'update'; rule: Named; why: 'reached' | 'names';
  source: { table: Named; auto_no: number | null; title: string };
  /** `on` = the rule waits for a moment, not a value; `value` is then null. */
  trigger: { field: Named; value: Named | Pick<ListOption, 'name_fa' | 'name_en'> | boolean | null; on?: AutoMoment }; target: Named; names: string[]; notes: AutoNote[] };
export type ConfirmPlan = { token: string; creates: ConfirmEntry[] };
export type CreatedRow = NewRowResult & { title: string };
/** Finished rows a rule left alone while it changed nothing else (one entry per rule and source row). */
export type SkippedRows = { target: Named; names: string[] };
/** Result of the three save functions; `created` / `updated` list rows made / changed by automations. */
export type AutoResult = { created?: CreatedRow[]; updated?: CreatedRow[]; skipped?: SkippedRows[] };
export type SavedRow = ErpRow & AutoResult;
export type TableWork = { finished: { field_id: string; options: string[] } | null;
  reminders: { field_id: string; days: number }[];
  /** The field shown as the number in "Assigned to me"; none = the row number. */
  number?: string | null };
export type WorkRow = { id: string; table_id: string; no: string | null; title: string; new: boolean;
  due: { field_id: string; date: string; state: 'overdue' | 'due_soon' } | null };
export type WorkList = { rows: WorkRow[]; totals: { new: number; due_soon: number; overdue: number; all: number };
  /** Both home tabs' counts. */
  tabs?: { assigned: number; created: number } };
export type WorkFilter = 'overdue' | 'due_soon' | 'new';
type RunRow = { id: string; table_id: string; title: string };
/** app_erp_automation_runs: one save that set the rule off. */
export type AutomationRun = { at: string; source: RunRow | null; rows: RunRow[] };
