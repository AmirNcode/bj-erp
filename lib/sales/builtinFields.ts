/**
 * The record fields the app itself defines (Settings › Fields lists them above the
 * company's own fields). Read-only: labels come from `sales.field.<key>`, types reuse
 * the custom field types, `list` = shown as a column of the records list
 * (`RecordsTable`; Value = Contract value, else Our total price). Order = the order
 * a record meets them (Received → decision → pricing → submitted → result → contract).
 */

import type { FieldType } from './types';

export type BuiltinField = { key: string; type: FieldType; list: boolean };

export const BUILTIN_RECORD_FIELDS: readonly BuiltinField[] = [
  { key: 'record_no', type: 'number', list: true },
  { key: 'title', type: 'text', list: true },
  { key: 'buyer', type: 'select', list: true },
  { key: 'client', type: 'select', list: true },
  { key: 'customer_ref', type: 'text', list: false },
  { key: 'source', type: 'select', list: false },
  { key: 'received_on', type: 'date', list: true },
  { key: 'project_site', type: 'text', list: false },
  { key: 'description', type: 'text', list: false },
  { key: 'owner', type: 'select', list: true },
  { key: 'stage', type: 'select', list: true },
  { key: 'currency', type: 'select', list: false },
  { key: 'proposal_due', type: 'date', list: false },
  { key: 'needs_quote', type: 'yes_no', list: false },
  { key: 'quote_due', type: 'date', list: false },
  { key: 'needs_bond', type: 'yes_no', list: false },
  { key: 'bond_due', type: 'date', list: false },
  { key: 'bid_decision', type: 'select', list: false },
  { key: 'decision_reason', type: 'text', list: false },
  { key: 'our_price', type: 'number', list: true },
  { key: 'submitted_on', type: 'date', list: false },
  { key: 'delivery_method', type: 'select', list: false },
  { key: 'received_by', type: 'text', list: false },
  { key: 'validity_days', type: 'number', list: false },
  { key: 'bid_result', type: 'select', list: false },
  { key: 'result_reason', type: 'text', list: false },
  { key: 'winning_bid', type: 'number', list: false },
  { key: 'winner_name', type: 'text', list: false },
  { key: 'total_value', type: 'number', list: true },
  { key: 'order_date', type: 'date', list: false },
  { key: 'contract_start', type: 'date', list: false },
  { key: 'delivery_duration', type: 'text', list: false },
  { key: 'delivery_date', type: 'date', list: false },
  { key: 'prepayment', type: 'yes_no', list: false },
  { key: 'prepayment_date', type: 'date', list: false },
  { key: 'addendum', type: 'yes_no', list: false },
];
