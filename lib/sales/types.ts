/**
 * FR-94 ERP › Sales: shapes of the JSON the app_sales_* functions return
 * (supabase/migrations/20261116200100_sales_functions.sql). Price keys are
 * optional: they are absent, not null, for a reader without `sales_prices`.
 */

export type SalesCaps = {
  edit: boolean;
  prices: boolean;
  prices_edit: boolean;
  bonds: boolean;
  bonds_edit: boolean;
  decide: boolean;
  reports: boolean;
  settings: boolean;
  items: boolean;
  items_edit: boolean;
  /** Admin only: archive, delete and restore a whole record. */
  remove_records: boolean;
  /** FR-98: create / edit customers and see their contact details (sales_customers). */
  customers: boolean;
  /** FR-98: bulk import of customers (sales_customers_import). */
  customers_import: boolean;
  /** FR-99: the Sales › Activity page (sales_activity). */
  activity: boolean;
  /** FR-100: edit the Record fields table (sales_fields). */
  fields: boolean;
  /** FR-100: export / import record fields (sales_fields_io). */
  fields_io: boolean;
};

export type FlowKind = 'bid' | 'contract';
export type StageKind = 'open' | 'lost' | 'no_bid' | 'cancelled' | 'done' | 'archived';
export type StageAction = 'decide' | 'quote' | 'submit';

export type Flow = { id: string; kind: FlowKind; name_fa: string; name_en: string };

export type Stage = {
  id: string;
  flow_id: string;
  position: number;
  name_fa: string;
  name_en: string;
  kind: StageKind;
  action: StageAction | null;
  code: string | null;
  owner_role_id: string | null;
  required: string[];
  active: boolean;
};

export type FieldType = 'text' | 'number' | 'date' | 'select' | 'yes_no';
export type FieldDef = {
  id: string;
  entity: 'rfp' | 'item';
  key: string;
  label_fa: string;
  label_en: string;
  type: FieldType;
  options: string[];
  position: number;
  show_in_list: boolean;
  active: boolean;
  /** rfp only: some record, deleted ones included, holds a non-empty value; the type is then fixed (FR-100). */
  used?: boolean;
};

export type FieldRowInput = { id: string | null; label_fa?: string; label_en?: string; type?: FieldType; options?: string[]; show_in_list?: boolean; active?: boolean };
export type FieldSaveCode = 'name_required' | 'name_taken' | 'type_invalid' | 'values_required' | 'type_in_use' | 'not_found';
export type FieldSaveError = { index: number; code: FieldSaveCode };
export type FieldSaveResult = { ok: true; added: number; updated: number; unchanged: number } | { ok: false; errors: FieldSaveError[] };

export type CustomerKind = 'government' | 'contractor' | 'private';
/** A customer as bootstrap lists it (FR-98: English name, incomplete flag). */
export type Customer = { id: string; name: string; name_en: string | null; kind: CustomerKind | null; incomplete: boolean };
export type Person = { id: string; name: string; personnel_no: string | null; role_ids: string[] };
export type RoleRef = { id: string; name: string };

export type SalesSettings = {
  next_record_no: number;
  warn_days: number;
  validity_days: number;
  doc_template: string[];
};

export type ImportBatch = {
  id: string;
  file_name: string | null;
  created_at: string;
  created_count: number;
  updated_count: number;
  skipped_count: number;
  records: number;
  untouched: number;
  kind: 'ledger' | 'inquiry';
  /** false while an inquiry import is still sending its parts (or was stopped). */
  closed: boolean;
};

/** A company-managed currency (sales_currencies); `decimals` is display only. */
export type Currency = {
  code: string;
  name_fa: string;
  name_en: string;
  symbol: string | null;
  decimals: number;
  active: boolean;
  position: number;
};

export type Bootstrap = {
  caps: SalesCaps;
  me: string;
  flows: Flow[];
  stages: Stage[];
  fields: FieldDef[];
  customers: Customer[];
  people: Person[];
  roles: RoleRef[];
  settings: SalesSettings;
  batches: ImportBatch[];
  currencies: Currency[];
};

export type CustomValues = Record<string, string | number | boolean>;

/** A product family (sales_products) with its item columns and their default values. */
export type Product = {
  id: string;
  code: string | null;
  name_fa: string;
  name_en: string;
  active: boolean;
  position: number;
  /** Item rows that picked this product. */
  used_count: number;
  fields: { field: string; default: string | number | boolean | null }[];
};

export type RecordRow = {
  id: string;
  record_no: number;
  revision: number;
  buyer_id: string | null;
  buyer_name: string | null;
  buyer_name_en?: string | null;
  buyer_kind: CustomerKind | null;
  client_id: string | null;
  client_name: string | null;
  client_name_en?: string | null;
  customer_ref: string | null;
  project_site: string | null;
  source: 'website' | 'email' | 'other' | null;
  title: string;
  description: string | null;
  received_on: string | null;
  flow_id: string;
  flow_kind: FlowKind;
  stage_id: string;
  stage_kind: StageKind;
  owner_id: string | null;
  owner_name: string | null;
  in_charge_text: string | null;
  bid_decision: 'pending' | 'bid' | 'no_bid';
  decided_at: string | null;
  decision_reason: string | null;
  needs_quote: boolean;
  needs_bond: boolean;
  proposal_due: string | null;
  quote_due: string | null;
  bond_due: string | null;
  submitted_on: string | null;
  delivery_method: 'hand' | 'courier' | null;
  received_by: string | null;
  validity_days: number | null;
  bid_result: 'won' | 'lost' | 'cancelled' | null;
  result_at: string | null;
  result_reason: string | null;
  currency: string | null;
  our_price?: number | null;
  winning_bid?: number | null;
  winner_name?: string | null;
  total_value?: number | null;
  order_date: string | null;
  contract_start: string | null;
  delivery_amount: number | null;
  delivery_unit: 'day' | 'week' | 'month' | null;
  delivery_text: string | null;
  delivery_date: string | null;
  prepayment: boolean | null;
  prepayment_date: string | null;
  addendum: boolean | null;
  custom: CustomValues;
  item_columns: Record<string, string[]> | null;
  imported: boolean;
  /** Set on a soft-deleted record (admin only ever sees one). */
  deleted_at: string | null;
  deleted_by_name: string | null;
  next_deadline: string | null;
  created_at: string;
  updated_at: string;
};

export type NodeRow = {
  id: string;
  parent_id: string | null;
  seq: number;
  code: string;
  depth: number;
  description: string | null;
  product_type: string | null;
  size: string | null;
  rating: string | null;
  qty: number | null;
  unit: string | null;
  custom: CustomValues;
  product_id: string | null;
  unit_price?: number | null;
};

export type BondKind = 'bid' | 'performance' | 'advance_payment';
export type BondStatus = 'needed' | 'requested' | 'issued' | 'delivered' | 'released' | 'expired' | 'void';
export type BondForm = 'bank' | 'safteh' | 'cheque';
/** Without `sales_bonds` only id, kind, seq and status arrive. */
export type Bond = {
  id: string;
  kind: BondKind;
  seq: number;
  status: BondStatus;
  percent?: number | null;
  form?: BondForm | null;
  amount?: number | null;
  currency?: string | null;
  bank?: string | null;
  number?: string | null;
  issued_on?: string | null;
  expires_on?: string | null;
  note?: string | null;
  imported?: boolean;
};

export type Payment = { id: string; seq: number; amount: number | null; paid_on: string | null; note: string | null };

export type DeadlineKind =
  | 'proposal_due' | 'quote_due' | 'bond_due' | 'offer_valid_until' | 'bond_expires' | 'delivery_due' | 'other';
export type Deadline = {
  id: string;
  kind: DeadlineKind;
  label: string | null;
  due_on: string;
  responsible_id: string | null;
  responsible_name: string | null;
  done_at: string | null;
  auto: boolean;
  created_at: string;
};
/** A row of the cross-record Deadlines page. */
export type DeadlineRow = Deadline & {
  rfp_id: string;
  record_no: number;
  title: string;
  stage_id: string;
  buyer_name: string | null;
  buyer_name_en?: string | null;
};

export type DocumentRow = {
  id: string;
  position: number;
  name: string;
  assignee_id: string | null;
  assignee_name: string | null;
  status: 'todo' | 'in_progress' | 'ready';
  note: string | null;
};

export type EventKind = 'created' | 'edit' | 'stage' | 'decision' | 'result' | 'comment' | 'import' | 'items' | 'finance' | 'file' | 'archived' | 'deleted' | 'restored';
export type EventRow = {
  id: string;
  at: string;
  kind: EventKind;
  actor_name: string | null;
  body: Record<string, unknown>;
};

export type SalesFile = {
  id: string;
  stage_id: string;
  name: string;
  size_bytes: number;
  uploaded_by: string | null;
  uploader_name: string | null;
  uploaded_at: string;
  can_delete: boolean;
};

export type RecordDetail = {
  record: RecordRow;
  nodes: NodeRow[];
  bonds: Bond[];
  payments?: Payment[];
  deadlines: Deadline[];
  documents: DocumentRow[];
  events: EventRow[];
  files: SalesFile[];
  quote_revisions?: number[];
};

export type PriceHistoryRow = {
  code: string;
  revision: number;
  product_type: string | null;
  size: string | null;
  rating: string | null;
  description: string | null;
  qty: number | null;
  unit: string | null;
  unit_price: number;
  quoted_on: string;
  rfp_id: string;
  record_no: number;
  currency: string | null;
  bid_result: 'won' | 'lost' | 'cancelled' | null;
  winning_bid: number | null;
  buyer_name: string | null;
  buyer_name_en?: string | null;
};

export type ImportResult = {
  batch_id: string;
  created: number;
  updated: number;
  skipped: number;
  /** Rows that matched a deleted record (also listed in skipped_rows with reason 'deleted'). */
  deleted?: number;
  skipped_rows: { rec: string | number | null; reason: 'bad_rec' | 'exists_in_app' | 'unreadable' | 'duplicate' | 'deleted' }[];
};

export type InquiryResultKey = 'won' | 'lost' | 'no_bid' | 'cancelled' | 'open' | 'archived';
export type InquiryImportResult = ImportResult & { by_result: Record<InquiryResultKey, number> };

/** Record numbers by origin (app_sales_record_numbers): what an import would do to each. */
export type RecordNumbers = { app: number[]; ledger: number[]; inquiry: number[] };

export type RecordFilters = {
  state?: 'open' | 'closed' | 'all' | 'deleted';
  flow?: FlowKind | '';
  stage?: string;
  owner?: string;
  buyer?: string;
  q?: string;
  limit?: number;
  sort?: RecordSort;
  dir?: 'asc' | 'desc';
  /** received_on range, ISO dates (§16.9). */
  from?: string;
  to?: string;
  result?: ResultFilter;
};
/** Result filter of lists and figures: by bid_result / bid_decision / stage kind (§16.9). */
export type ResultFilter = 'won' | 'lost' | 'no_bid' | 'cancelled' | 'open' | 'archived';
/** Filters of the Customers tab and a customer page: records counted in figures and metrics. */
export type CustomerFilters = {
  from?: string;
  to?: string;
  result?: ResultFilter;
  owner?: string;
  kind?: CustomerKind;
  /** FR-98: Customers tab only — customers with missing data. */
  incomplete?: '1';
};
export type RecordSort = 'record_no' | 'received_on' | 'buyer' | 'title' | 'stage' | 'owner' | 'deadline' | 'value';
export type RecordPage = { rows: RecordRow[]; total: number; truncated: boolean };

export type CustomerRef = { id: string; name: string; name_en?: string | null; kind: CustomerKind | null; incomplete?: boolean };
export type AddedCustomer = CustomerRef & { existed: boolean };
export type SimilarCustomer = CustomerRef & { distance: number };

/** One row of the Customers tab (app_sales_customers); value keys only for sales_prices holders. */
export type CustomerSummary = {
  id: string;
  name: string;
  name_en: string | null;
  kind: CustomerKind | null;
  /** FR-99: description of activity (not private); the Customers tab search reads it. */
  activity: string | null;
  /** FR-98: required fields still empty (spec §4 keys); empty = complete. */
  missing: CustomerMissingKey[];
  records: number;
  as_client: number;
  open: number;
  won: number;
  lost: number;
  no_bid: number;
  archived: number;
  cancelled: number;
  decided: number;
  win_rate: number | null;
  first_inquiry: string | null;
  last_inquiry: string | null;
  next_deadline: string | null;
  main_owner_name: string | null;
  contract_value?: Record<string, number>;
  quoted?: Record<string, number>;
  /** Won records: contract value, else our won price, per currency (§16.8). */
  sales?: Record<string, number>;
};

export type CustomerDetail = {
  customer: CustomerSummary;
  /** Gregorian year of received_on; the page shows it as a Persian year range. */
  per_year: { year: number; total: number; won: number; lost: number }[];
  client_of: { id: string; name: string; name_en: string | null; count: number }[];
  top_words: { word: string; count: number }[];
  /** People in charge on this customer's records (owner set), for the page's filter. */
  owners: { id: string; name: string; count: number }[];
  /** FR-98: the registry profile; ceo_name / ceo_phone / address / people only for `customers` holders. */
  profile: CustomerProfile;
};

export type SalesReport = {
  pipeline: { stage_id: string; count: number; value?: Record<string, number> }[];
  decided: { buyer_id: string | null; buyer_name: string | null; buyer_name_en: string | null; result_at: string; bid_result: 'won' | 'lost' | 'cancelled' }[];
};

/** Figure strip of the Customers tab (all) or one customer page (§16.8). Money keys only with sales_prices. */
export type SalesMetrics = {
  projects: number;
  active: number;
  won: number;
  lost: number;
  decided: number;
  win_rate: number | null;
  /** All-customers view only. */
  customers?: number;
  new_customers?: number;
  sales_all?: Record<string, number>;
  sales_ytd?: Record<string, number>;
  sales_prev_year?: Record<string, number>;
  pipeline?: Record<string, number>;
  /** One-customer view only: this customer's fraction of all sales, per currency. */
  share?: Record<string, number>;
  last_sale_on?: string | null;
};

/** An in-charge name kept as text, for the Name matching page. */
export type PersonToMatch = { name: string; count: number; matched_id: string | null; matched_name: string | null };
export type NameAlias = {
  id: string;
  kind: 'customer' | 'person';
  alias: string;
  target_id: string;
  target_name: string | null;
  created_at: string;
};

// ───────────────────────────────────────────── FR-98 customer registry

export type CustomerMissingKey =
  | 'name_en' | 'kind' | 'ceo_name' | 'province' | 'city' | 'address' | 'phones' | 'rank' | 'category' | 'grade_or_activity';
export type ContactLabel = 'office' | 'mobile' | 'fax' | 'other';
/** FR-99: one number of a key person (or of the company line). */
export type CustomerPhone = { id?: string; label: ContactLabel; phone: string };
/** FR-99: a phone-book entry: a key person, or a company line (no name, no title). */
export type CustomerPerson = {
  id?: string;
  name: string | null;
  title_id: string | null;
  title_fa?: string | null;
  title_en?: string | null;
  title_active?: boolean | null;
  email: string | null;
  phones: CustomerPhone[];
};
/** FR-99: a title from the managed list (Settings › Customer lists). */
export type ContactTitle = { id: string; name_fa: string; name_en: string | null; active: boolean; position: number };

/** app_sales_customer → profile, app_sales_save_customer's result. */
export type CustomerProfile = {
  id: string;
  name: string;
  name_en: string | null;
  kind: CustomerKind | null;
  rank: number | null;
  category_id: string | null;
  category_fa: string | null;
  category_en: string | null;
  /** Further rank + category pairs (the first pair is rank / category_id above). */
  grades: CustomerGrade[];
  province_code: string | null;
  province_fa: string | null;
  province_en: string | null;
  city_id: string | null;
  city_fa: string | null;
  city_en: string | null;
  missing: CustomerMissingKey[];
  created_at: string;
  updated_at: string | null;
  /** FR-99: what the company does (not private). */
  activity: string | null;
  created_by_name: string | null;
  /** Only for sales_customers holders. */
  ceo_name?: string | null;
  ceo_phone?: string | null;
  address?: string | null;
  people?: CustomerPerson[];
};

/** A contractor's further rank + category pair (always complete). */
export type CustomerGrade = { rank: number; category_id: string; category_fa: string; category_en: string | null };

/** What the customer form sends to app_sales_save_customer. */
export type CustomerInput = {
  name: string;
  name_en: string | null;
  kind: CustomerKind | null;
  ceo_name: string | null;
  province_code: string | null;
  city_id: string | null;
  address: string | null;
  rank: number | null;
  category_id: string | null;
  /** Further pairs, both values set; the first pair travels in rank / category_id. */
  grades: { rank: number; category_id: string }[];
  ceo_phone: string | null;
  activity: string | null;
  people: CustomerPerson[];
};

export type Province = { code: string; name_fa: string; name_en: string };
export type City = { id: string; province_code: string; name_fa: string; name_en: string | null; active: boolean };
export type ContractorCategory = { id: string; name_fa: string; name_en: string | null; active: boolean; position: number };
/** app_sales_customer_lists: inactive entries only for sales_settings holders. */
export type CustomerLists = { provinces: Province[]; cities: City[]; categories: ContractorCategory[]; titles: ContactTitle[] };

/** A refused save because the name (or English name) belongs to another customer. */
export type DuplicateCustomer = { id: string; name: string; name_en: string | null };

// Bulk import (app_sales_customer_import_preview / _import; plan "Task 4 contract").
export type CustomerImportCells = {
  row: number;
  name?: string; name_en?: string; kind?: string; ceo_name?: string; province?: string; city?: string;
  address?: string; rank?: string; category?: string; contact_person?: string; contact_title?: string;
  contact_label?: string; phone?: string; email?: string;
  /** FR-99: the two columns appended after Email. */
  ceo_phone?: string; activity?: string;
};
export type ImportAction = 'skip' | 'update' | 'overwrite';
export type ImportListDecision = { action: 'create' } | { action: 'use'; id: string } | { action: 'empty' };
/** FR-99: the phone-book entry a row would add (phones empty when no valid number). */
export type CustomerImportEntry = { name: string | null; title_id: string | null; email: string | null; phones: { label: ContactLabel; phone: string }[] } | null;
export type CustomerImportPreviewRow = {
  row: number;
  status: 'new' | 'match' | 'error';
  error: 'no_name' | 'duplicate_in_file' | 'invalid' | null;
  match: DuplicateCustomer | null;
  values: Partial<Record<'name' | 'name_en' | 'kind' | 'ceo_name' | 'ceo_phone' | 'activity' | 'province_code' | 'city_id' | 'address' | 'rank' | 'category_id', string | number | null>>;
  contact: CustomerImportEntry;
  /** `detail`: for field `contact`, which part (person, phone, email, label, title). */
  dropped: { field: string; reason: 'invalid' | 'unknown' | 'duplicate' | 'not_contractor'; detail?: string }[];
  unknown: { field: 'city' | 'category' | 'title'; key: string; value: string }[];
  incomplete: boolean;
};
export type CustomerImportPreview = {
  rows: CustomerImportPreviewRow[];
  unknown: {
    categories: { key: string; value: string; rows: number }[];
    cities: { key: string; value: string; province_code: string; rows: number }[];
    /** FR-99: contact titles not in the list (never created by an import). */
    titles: { key: string; value: string; rows: number }[];
  };
  counts: { new: number; match: number; error: number };
};
export type CustomerImportRequest = {
  file_name: string;
  rows: CustomerImportCells[];
  default_action: ImportAction;
  actions: Record<string, ImportAction>;
  categories: Record<string, ImportListDecision>;
  /** Key: `${province_code}|${key}`. */
  cities: Record<string, ImportListDecision>;
  /** FR-99: key = unknown title key; only `use` / `empty` are accepted (absent = empty). */
  titles: Record<string, { action: 'use'; id: string } | { action: 'empty' }>;
};
export type CustomerImportResult = {
  /** null when the import created and updated nothing (no batch is kept). */
  batch_id: string | null; created: number; updated: number; skipped: number; incomplete: number; dropped: number;
};
export type CustomerImportBatch = {
  id: string; file_name: string | null; created_at: string; created_by_name: string | null;
  created_count: number; updated_count: number; skipped_count: number; remaining: number;
};

// ───────────────────────────────────────────── FR-99 history

/** One change line of a history body (private values stripped for readers without `sales_customers`). */
export type HistoryChange = {
  field: string;
  from?: unknown;
  to?: unknown;
  private?: boolean;
  hidden?: boolean;
  /** Phone-book change: counts of entries (readers with `sales_customers` only). */
  added?: number;
  removed?: number;
  changed?: number;
};

/** One row of a customer / product history or of the Sales › Activity page. */
export type HistoryRow = {
  id: string;
  at: string;
  actor_id: string | null;
  actor_name: string | null;
  entity: 'record' | 'customer' | 'product' | 'settings' | 'import';
  entity_id: string | null;
  entity_label: string | null;
  action: string;
  body: Record<string, unknown>;
  /** Activity page rows: `record` = sales_events, `audit` = sales_audit. */
  source?: 'record' | 'audit';
  /** Activity page rows: the item still exists (so it can be linked). */
  exists?: boolean;
};
export type ActivityCursor = { at: string; id: string };
export type ActivityPage = { rows: HistoryRow[]; next: ActivityCursor | null };
export type ActivityFilters = {
  actor?: string;
  from?: string;
  to?: string;
  entity?: HistoryRow['entity'];
  before?: ActivityCursor;
};
