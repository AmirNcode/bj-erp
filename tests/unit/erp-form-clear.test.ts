import { describe, expect, it } from 'vitest';
import {
  applyChange, applyClears, clearNames, markInvalid, rebase, startFill, submitClears, type FillState,
} from '@/lib/erp/formClear';
import { changedCells, createCells, type FormValues } from '@/lib/erp/forms';
import { addDraft, draftFill, draftHasEntries, fillDraft, newRowsPayload } from '@/lib/erp/subforms';
import type { CellValue, ErpField, ErpForm, FormItem } from '@/lib/erp/types';

const fld = (id: string, type: ErpField['type'], config: ErpField['config'] = {}): ErpField =>
  ({ id, table_id: 't', type, name_fa: id, name_en: id, config, position: 0, active: true });
const opts = ['a', 'b', 'c'].map((id) => ({ id, name_fa: id, name_en: id, color: 'gray' as const, active: true }));
const box = { show_when: { field_id: 'bond', values: true as const } };
const item = (field_id: string, over: object = {}): FormItem => ({ t: 'field', field_id, required: false, ...over });
const form = (kind: 'create' | 'update', over: Partial<ErpForm> = {}): ErpForm => ({
  id: 'f', table_id: 't', kind, name_fa: 'f', name_en: 'f', position: 0, active: true, intro_fa: null, intro_en: null,
  version: 1, created_at: '', created_by: null, updated_at: '', updated_by: null,
  table: { id: 't', name_fa: 't', name_en: 't', schema_version: 1, access: 'form', primary_field_id: 'title' }, linked: {},
  fields: [
    fld('title', 'text'), fld('bond', 'checkbox'), fld('amount', 'number'), fld('days', 'number'),
    fld('tag', 'single_select', { options: opts, default: 'a' }), fld('kind', 'single_select', { options: opts }), fld('note', 'text'),
  ],
  items: [
    item('title'), item('bond'), item('amount', box), item('days', { ...box, required: true }), item('tag', box),
    item('kind'), item('note', { show_when: { field_id: 'kind', values: ['a', 'b'] } }),
  ],
  ...over,
});
const upd = form('update');
const add = form('create');
/** Changes one after another; every question is answered Yes. */
const go = (f: ErpForm, s: FillState, ...steps: [string, CellValue | null][]) =>
  steps.reduce((x, [id, v]) => applyChange(f, x, id, v, true), s);
const sent = (s: FillState) => changedCells(upd, s.before, s.values, true);
const stored: FormValues = { title: 'T', bond: true, amount: 100, days: 30, kind: 'a', note: 'n' };

describe('update form', () => {
  it('unticking asks about what is filled in, then sends nulls', () => {
    const s = startFill(upd, stored, true);
    expect(clearNames(upd, s, 'bond', false)).toEqual(['amount', 'days']);
    expect(sent(go(upd, s, ['bond', false]))).toEqual({ bond: null, amount: null, days: null });
  });
  it('nothing filled in: no question, nothing sent for it', () => {
    const s = startFill(upd, { bond: true }, true);
    expect(clearNames(upd, s, 'bond', false)).toEqual([]);
    expect(sent(go(upd, s, ['bond', false]))).toEqual({ bond: null });
  });
  it('typed text that does not parse is asked about, and is forgotten once hidden', () => {
    const s = markInvalid(startFill(upd, { bond: true }, true), 'amount');
    expect(clearNames(upd, s, 'bond', false)).toEqual(['amount']);
    expect([...go(upd, s, ['bond', false]).invalid]).toEqual([]);
  });
  it('tick, type, untick: asks, then the form has nothing to send', () => {
    const s = go(upd, startFill(upd, { title: 'T' }, true), ['bond', true], ['amount', 5]);
    expect(clearNames(upd, s, 'bond', false)).toEqual(['amount']);
    expect(sent(go(upd, s, ['bond', false]))).toEqual({});
  });
  it('untick and tick again brings the stored values back', () => {
    const s = go(upd, startFill(upd, stored, true), ['bond', false], ['bond', true]);
    expect(s.values).toMatchObject({ amount: 100, days: 30 });
    expect(sent(s)).toEqual({});
    expect([...s.cleared]).toEqual([]);
  });
  it('a value the grid put in a hidden field: not sent, shown on tick, kept on untick without a question', () => {
    const s = startFill(upd, { amount: 55 }, true);
    expect(sent(go(upd, s, ['title', 'x']))).toEqual({ title: 'x' });
    const on = go(upd, s, ['bond', true]);
    expect(on.values.amount).toBe(55);
    expect(clearNames(upd, on, 'bond', false)).toEqual([]);
    expect(sent(go(upd, on, ['bond', false]))).toEqual({});
    const typed = go(upd, on, ['amount', 56]);
    expect(clearNames(upd, typed, 'bond', false)).toEqual(['amount']);
    expect(sent(go(upd, typed, ['bond', false]))).toEqual({});
  });
  it('a list: to an option that shows it nothing happens; back to another one gives an empty field', () => {
    const s = startFill(upd, stored, true);
    expect(clearNames(upd, s, 'kind', 'b')).toEqual([]);
    expect(clearNames(upd, s, 'kind', 'c')).toEqual(['note']);
    expect(sent(go(upd, s, ['kind', 'c'], ['kind', 'b']))).toEqual({ kind: 'b', note: null });
    expect(sent(go(upd, s, ['kind', 'c'], ['kind', 'a']))).toEqual({});
  });
});

describe('a fresh row', () => {
  const agreed = go(upd, startFill(upd, stored, true), ['bond', false]);
  it('a Yes for 100 never clears the 500 entered since', () => {
    const { state, dropped } = rebase(upd, agreed, { ...stored, amount: 500 }, true);
    expect(dropped).toEqual([]);
    expect(state.values).toMatchObject({ bond: false, amount: 500, days: 30 });
    expect(submitClears(upd, state)).toEqual(['amount', 'days']);
    expect(sent(applyClears(upd, state, ['amount', 'days']))).toEqual({ bond: null, amount: null, days: null });
  });
  it('keeps own edits, takes the rest from the row', () => {
    const s = go(upd, startFill(upd, stored, true), ['title', 'mine'], ['amount', null]);
    const { state } = rebase(upd, s, { ...stored, title: 'theirs', days: 31, amount: 7 }, true);
    expect(sent(state)).toEqual({ title: 'mine', amount: null });
    expect(state.values.days).toBe(31);
  });
  it('hidden, then shown empty by another option: the empty box is the person\'s own answer', () => {
    const s = go(upd, startFill(upd, stored, true), ['kind', 'c'], ['kind', 'b']);
    for (const note of ['n', 'theirs']) {
      const { state, dropped } = rebase(upd, s, { ...stored, title: 'theirs', note }, true);
      expect(dropped).toEqual([]);
      expect(sent(state)).toEqual({ kind: 'b', note: null });
    }
  });
  it('names a visible field whose unreadable text gives way to a newer value', () => {
    const s = markInvalid(go(upd, startFill(upd, stored, true), ['title', 'mine']), 'amount');
    const newer = rebase(upd, s, { ...stored, amount: 7 }, true);
    expect(newer.dropped).toEqual(['amount']);
    expect(newer.state.values.amount).toBe(7);
    const same = rebase(upd, s, { ...stored, days: 31 }, true);
    expect(same.dropped).toEqual([]);
    expect([...same.state.invalid]).toEqual(['amount']);
  });
  it('drops and names own edits of a field the row now hides', () => {
    const s = markInvalid(go(upd, startFill(upd, stored, true), ['amount', 101], ['title', 'mine']), 'days');
    const { state, dropped } = rebase(upd, s, { ...stored, bond: false, amount: null, days: null }, true);
    expect(dropped).toEqual(['amount', 'days']);
    expect(sent(state)).toEqual({ title: 'mine' });
    expect([...state.invalid]).toEqual([]);
  });
  it('nothing to ask when the record hides them already', () => {
    expect(submitClears(upd, startFill(upd, { amount: 55 }, true))).toEqual([]);
  });
});

describe('new record', () => {
  const cells = (s: FillState) => createCells(add, s.values, true);
  it('a default that starts hidden is sent as null', () => {
    const s = startFill(add, null, true);
    expect(s.values.tag).toBeNull();
    expect(cells(go(add, s, ['title', 'x']))).toEqual({ title: 'x', tag: null });
  });
  it('gets its default when it first shows, and again after hiding', () => {
    const s = go(add, startFill(add, null, true), ['bond', true]);
    expect(s.values.tag).toBe('a');
    expect(go(add, s, ['bond', false], ['bond', true]).values.tag).toBe('a');
  });
  it('an untouched default is no question; one that was chosen is, even the same one', () => {
    const s = go(add, startFill(add, null, true), ['bond', true]);
    expect(clearNames(add, s, 'bond', false)).toEqual([]);
    expect(clearNames(add, go(add, s, ['tag', 'b'], ['tag', 'a']), 'bond', false)).toEqual(['tag']);
  });
  it('a typed value is asked about and gone after hiding', () => {
    const s = go(add, startFill(add, null, true), ['bond', true], ['amount', 9]);
    expect(clearNames(add, s, 'bond', false)).toEqual(['amount']);
    expect(cells(go(add, s, ['bond', false]))).toEqual({ tag: null });
    expect(go(add, s, ['bond', false], ['bond', true]).values.amount).toBeNull();
  });
  it('after the form was reloaded: entries stay, those of a field it now hides are named', () => {
    const before = form('create', { items: add.items.map((x) => (x.t === 'field' ? { ...x, show_when: undefined } : x)) });
    const s = go(before, startFill(before, null, true), ['title', 'x'], ['amount', 3]);
    const { state, dropped } = rebase(add, s, null, true);
    expect(dropped).toEqual(['amount']);
    expect(cells(state)).toEqual({ title: 'x', tag: null });
  });
});

describe('rows of a sub-form', () => {
  const link = fld('l', 'link', { multiple: true });
  const start = startFill(add, null, true);
  const two = () => {
    const a = addDraft({}, [], link, 'c', 'r1', start.values, [...start.cleared]);
    return addDraft(a.values, a.drafts, link, 'c', 'r2', start.values, [...start.cleared]).drafts;
  };
  it('one with only nulls made by hiding is still blank', () => {
    expect(draftHasEntries(two()[0], add)).toBe(false);
  });
  it('a default the person removed counts as an entry', () => {
    const [d] = two();
    const open = fillDraft(d, go(add, draftFill(d), ['bond', true]));
    expect(draftHasEntries(fillDraft(open, go(add, draftFill(open), ['tag', null])), add)).toBe(true);
  });
  it('two rows keep their own state, and hidden defaults are sent as null', () => {
    const [d1, d2] = two();
    const one = fillDraft(d1, go(add, draftFill(d1), ['bond', true], ['amount', 1], ['days', 2]));
    const parent = form('create', { subforms: { c: add } });
    const rows = newRowsPayload(parent, { l: ['r1', 'r2'] }, [one, fillDraft(d2, go(add, draftFill(d2), ['title', 'two']))], true);
    expect(rows.map((r) => r.cells)).toEqual([{ bond: true, amount: 1, days: 2, tag: 'a' }, { title: 'two', tag: null }]);
  });
});
