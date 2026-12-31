// What happens to values when a form hides or shows a field (FR-107, spec §5.2). Pure; no Next.js imports.
// The server never clears anything: every clearing is a `null` this file puts in after the person agreed.
import { defaultValues, hiddenIds, isEmptyValue, sameValue, visibleItems, type FormValues } from '@/lib/erp/forms';
import type { CellValue, ErpForm } from '@/lib/erp/types';

/** One form being filled: the page's own, or one new row of a sub-form. A `create` form has `before = {}`. */
export type FillState = {
  /** The record as loaded. */
  before: FormValues;
  values: FormValues;
  /** Fields whose typed text does not parse; `values` still holds the last good value. */
  invalid: ReadonlySet<string>;
  /** Fields the person changed, even back to the default. */
  touched: ReadonlySet<string>;
  /** Hidden fields whose `null` came from the form hiding them, not from the person. */
  cleared: ReadonlySet<string>;
};

const plus = (s: ReadonlySet<string>, id: string): Set<string> => new Set(s).add(id);
const minus = (s: ReadonlySet<string>, ids: Iterable<string>): Set<string> => {
  const out = new Set(s);
  for (const x of ids) out.delete(x);
  return out;
};
const isNew = (form: ErpForm) => form.kind === 'create';

/** A new record (`before` null): defaults, with the ones that start hidden left empty. Else the stored values. */
export function startFill(form: ErpForm, before: FormValues | null, canAssign: boolean, initial: FormValues = {}): FillState {
  const base = { invalid: new Set<string>(), touched: new Set<string>() };
  if (before) return { ...base, before, values: before, cleared: new Set() };
  const values: FormValues = { ...defaultValues(form, canAssign), ...initial };
  const hidden = hiddenIds(form, values);
  for (const id of hidden) values[id] = null;
  return { ...base, before: {}, values, cleared: hidden };
}

/** Would hiding this field lose something the person can see or typed? */
function holdsSomething(form: ErpForm, s: FillState, id: string): boolean {
  if (s.invalid.has(id)) return true;
  if (isEmptyValue(s.values[id])) return false;
  if (isNew(form)) return s.touched.has(id) || !sameValue(s.values[id], form.fields.find((f) => f.id === id)?.config?.default);
  // Hidden on the stored record too: it goes back to the stored value, so only what was typed since is lost.
  return !hiddenIds(form, s.before).has(id) || !sameValue(s.values[id], s.before[id]);
}

/** Fields (form order) that this change would hide and empty: ask first. Empty = no question. */
export function clearNames(form: ErpForm, s: FillState, id: string, value: CellValue | null): string[] {
  const was = hiddenIds(form, s.values);
  return [...hiddenIds(form, { ...s.values, [id]: value })].filter((x) => !was.has(x) && holdsSomething(form, s, x));
}

/** The change, with what it hides emptied and what it shows brought back. */
export function applyChange(form: ErpForm, s: FillState, id: string, value: CellValue | null, canAssign: boolean): FillState {
  const values = { ...s.values, [id]: value };
  let { invalid, touched, cleared }: Pick<FillState, 'invalid' | 'touched' | 'cleared'> = {
    invalid: minus(s.invalid, [id]), touched: plus(s.touched, id), cleared: minus(s.cleared, [id]),
  };
  const was = hiddenIds(form, s.values);
  const now = hiddenIds(form, values);
  const stored = hiddenIds(form, s.before);
  for (const x of now) {
    if (was.has(x)) continue;
    invalid = minus(invalid, [x]);
    touched = minus(touched, [x]);
    if (isNew(form) || (!stored.has(x) && !isEmptyValue(s.before[x]))) {
      values[x] = null;
      cleared = plus(cleared, x);
    } else {
      // Nothing stored to clear, or hidden on the record already: the submit must not mention it.
      values[x] = s.before[x] ?? null;
      cleared = minus(cleared, [x]);
    }
  }
  const defaults = isNew(form) ? defaultValues(form, canAssign) : {};
  for (const x of was) {
    if (now.has(x) || !cleared.has(x)) continue;
    if (isNew(form)) values[x] = defaults[x] ?? null;
    // Back where the record has it: as if nothing happened. Another option that shows it: an empty field, which from
    // here on is the person's own answer (they see it empty), so a fresh row must not fill it.
    else if (sameValue(value, s.before[id])) values[x] = s.before[x] ?? null;
    cleared = minus(cleared, [x]);
  }
  return { before: s.before, values, invalid, touched, cleared };
}

/** Text that does not parse was typed: the last good value stays. */
export const markInvalid = (s: FillState, id: string): FillState => ({ ...s, invalid: plus(s.invalid, id), touched: plus(s.touched, id) });

/**
 * The state on a fresh row (`fresh` null: a new record, after the form itself was reloaded). The person's own edits
 * stay; nulls that came from hiding do not, so agreeing to clear 100 never clears the 500 entered since. Edits of a
 * field that is hidden now are dropped and returned: the server would refuse them. So is text that does not parse
 * where the row has a newer value.
 */
export function rebase(form: ErpForm, s: FillState, fresh: FormValues | null, canAssign: boolean): { state: FillState; dropped: string[] } {
  const base: FormValues = fresh ? { ...fresh } : defaultValues(form, canAssign);
  const values = { ...base };
  const onForm = new Set(visibleItems(form).flatMap((it) => (it.t === 'field' ? [it.field_id] : [])));
  const own = new Set<string>();
  for (const k of new Set([...Object.keys(s.before), ...Object.keys(s.values)])) {
    if (s.cleared.has(k) || !onForm.has(k)) continue;
    if (fresh ? sameValue(s.values[k], s.before[k]) : !s.touched.has(k)) continue;
    own.add(k);
    values[k] = s.values[k] ?? null;
  }
  const dropped: string[] = [];
  const hidden = hiddenIds(form, values);
  const cleared = new Set<string>();
  for (const x of hidden) {
    if (s.invalid.has(x) || (own.has(x) && !sameValue(values[x], base[x]))) dropped.push(x);
    values[x] = fresh ? fresh[x] ?? null : null;
    if (!fresh) cleared.add(x);
  }
  const here = (x: string) => !hidden.has(x) && onForm.has(x);
  // A field that took another value is drawn again, without the text that did not parse.
  const invalid = new Set([...s.invalid].filter((x) => here(x) && sameValue(values[x], s.values[x])));
  for (const x of s.invalid) if (here(x) && !invalid.has(x)) dropped.push(x);
  return {
    state: {
      before: fresh ?? {}, values, cleared, invalid, touched: new Set([...s.touched].filter(here)),
    },
    dropped,
  };
}

/** Fields this submit hides that still hold a value (someone filled them meanwhile): ask before sending. */
export function submitClears(form: ErpForm, s: FillState): string[] {
  const stored = hiddenIds(form, s.before);
  return [...hiddenIds(form, s.values)].filter((x) => (isNew(form) || !stored.has(x)) && !isEmptyValue(s.values[x]));
}

export function applyClears(form: ErpForm, s: FillState, ids: string[]): FillState {
  const values = { ...s.values };
  for (const x of ids) values[x] = null;
  return { ...s, values, invalid: minus(s.invalid, ids), touched: minus(s.touched, ids), cleared: new Set([...s.cleared, ...ids]) };
}
