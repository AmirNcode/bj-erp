import { describe, expect, it } from 'vitest';
import {
  MAX_NEW_ROWS, addDraft, draftHasEntries, draftLabel, draftMissing, dropUnlinkedDrafts, errorTarget, mergePick,
  newRowsPayload, removeDraft, withoutDrafts, type NewRowDraft,
} from '@/lib/erp/subforms';
import { erpErrorText, linkTakenText } from '@/lib/erp/fieldForm';
import type { ErpField, ErpForm } from '@/lib/erp/types';

const f = (o: Partial<ErpField> & { id: string }): ErpField => ({
  table_id: 't', type: 'text', name_fa: o.id, name_en: o.id, config: {}, position: 1, active: true, ...o,
});
const multi = f({ id: 'lk', type: 'link', config: { multiple: true } });
const single = f({ id: 'lk', type: 'link', config: { multiple: false } });

const sub = (access: 'form' | 'edit' = 'form'): ErpForm => ({
  id: 'sf', version: 7, items: [
    { t: 'field', field_id: 'name', required: true },
    { t: 'field', field_id: 'owner', required: false },
  ],
  fields: [f({ id: 'name' }), f({ id: 'owner', type: 'person', config: { assign: true } })],
  table: { id: 'tt', name_fa: 'x', name_en: null, schema_version: 1, access, primary_field_id: 'name' },
} as unknown as ErpForm);

const draft = (id: string, values: NewRowDraft['values'] = {}, fieldId = 'lk'): NewRowDraft =>
  ({ id, fieldId, formId: 'sf', values });

describe('addDraft / removeDraft', () => {
  it('appends to a multiple link', () => {
    const r = addDraft({ lk: ['a'] }, [], multi, 'sf', 'n1');
    expect(r.values.lk).toEqual(['a', 'n1']);
    expect(r.drafts).toEqual([draft('n1')]);
  });
  it('single link replaces the picked id and an earlier draft', () => {
    const r = addDraft({ lk: ['n1'] }, [draft('n1')], single, 'sf', 'n2');
    expect(r.values.lk).toEqual(['n2']);
    expect(r.drafts.map((d) => d.id)).toEqual(['n2']);
  });
  it('a single link gets its picked row back when the new row is removed or ignored', () => {
    const a = addDraft({ lk: ['x'] }, [], single, 'sf', 'n1');
    expect(a.values.lk).toEqual(['n1']);
    expect(removeDraft(a.values, a.drafts, 'n1').values.lk).toEqual(['x']);
    expect(withoutDrafts(a.values, a.drafts).lk).toEqual(['x']);
    const b = addDraft(a.values, a.drafts, single, 'sf', 'n2'); // a second new row keeps the same origin
    expect(withoutDrafts(b.values, b.drafts).lk).toEqual(['x']);
  });
  it('the 21st add is a no-op', () => {
    let values: NewRowDraft['values'] = { lk: [] };
    let drafts: NewRowDraft[] = [];
    for (let i = 0; i < MAX_NEW_ROWS; i++) ({ values, drafts } = addDraft(values, drafts, multi, 'sf', `n${i}`));
    const r = addDraft(values, drafts, multi, 'sf', 'extra');
    expect(r.drafts).toHaveLength(MAX_NEW_ROWS);
    expect(r.values).toBe(values);
  });
  it('remove drops the id and the draft', () => {
    const r = removeDraft({ lk: ['a', 'n1'] }, [draft('n1')], 'n1');
    expect(r.values.lk).toEqual(['a']);
    expect(r.drafts).toEqual([]);
  });
});

describe('mergePick', () => {
  it('multiple keeps drafts and appends picks', () => {
    expect(mergePick(['a', 'n1'], ['n1'], ['a', 'b'], true)).toEqual(['a', 'n1', 'b']);
    expect(mergePick(['a', 'n1'], ['n1'], ['b'], true)).toEqual(['n1', 'b']);
  });
  it('single with a pick drops the draft id', () => expect(mergePick(['n1'], ['n1'], ['p'], false)).toEqual(['p']));
  it('single with an empty pick keeps the draft', () => expect(mergePick(['n1'], ['n1'], [], false)).toEqual(['n1']));
});

describe('dropUnlinkedDrafts', () => {
  it('removes drafts of the field no longer in value', () => {
    const ds = [draft('n1'), draft('n2'), draft('n3', {}, 'other')];
    expect(dropUnlinkedDrafts(ds, 'lk', ['n1']).map((d) => d.id)).toEqual(['n1', 'n3']);
  });
});

describe('draft state', () => {
  it('draftHasEntries', () => {
    expect(draftHasEntries(draft('n', { name: '' }))).toBe(false);
    expect(draftHasEntries(draft('n', { name: 'x' }))).toBe(true);
  });
  it('draftMissing', () => expect(draftMissing(sub(), draft('n'))).toEqual(['name']));
  it('draftLabel', () => {
    expect(draftLabel(sub(), draft('n', { name: '  Ali ' }))).toBe('Ali');
    expect(draftLabel(sub(), draft('n', { name: 12 }))).toBe('12');
    expect(draftLabel(sub(), draft('n', { name: '  ' }))).toBe('');
    expect(draftLabel(sub(), draft('n'))).toBe('');
  });
});

describe('newRowsPayload', () => {
  const parent = { subforms: { sf: sub() } } as unknown as ErpForm;
  it('skips drafts not in values or without a sub-form, uses sub.version', () => {
    const ds = [draft('n1', { name: 'A' }), draft('n2', { name: 'B' }), { ...draft('n3', { name: 'C' }), formId: 'gone' }];
    const out = newRowsPayload(parent, { lk: ['n1', 'n3'] }, ds, false);
    expect(out).toEqual([{ id: 'n1', form: 'sf', form_version: 7, field: 'lk', cells: { name: 'A' } }]);
  });
  it('strips assign person keys unless builder / edit', () => {
    const ds = [draft('n1', { name: 'A', owner: 'u1' })];
    expect(newRowsPayload(parent, { lk: ['n1'] }, ds, false)[0].cells).toEqual({ name: 'A' });
    expect(newRowsPayload(parent, { lk: ['n1'] }, ds, true)[0].cells).toEqual({ name: 'A', owner: 'u1' });
    const p2 = { subforms: { sf: sub('edit') } } as unknown as ErpForm;
    expect(newRowsPayload(p2, { lk: ['n1'] }, ds, false)[0].cells).toEqual({ name: 'A', owner: 'u1' });
  });
});

describe('errorTarget', () => {
  it('reads new_row and field_id', () => {
    expect(errorTarget({ code: 'invalid', new_row: 'n1', field_id: 'x' })).toEqual({ newRow: 'n1', fieldId: 'x' });
    expect(errorTarget({ code: 'invalid' })).toEqual({ newRow: null, fieldId: null });
  });
});

describe('linkTakenText', () => {
  const t = (k: string, v?: Record<string, string | number>) => `${k}|${JSON.stringify(v ?? {})}`;
  const e = { reason: 'link_single', names: ['R', 'H'], clash_name_fa: 'شرکت', clash_name_en: 'Company' };
  it('uses the fa / en field name', () => {
    expect(linkTakenText(t, e, 'fa')).toBe('errors.link_taken|{"row":"R","holder":"H","field":"شرکت"}');
    expect(linkTakenText(t, e, 'en')).toContain('"field":"Company"');
    expect(linkTakenText(t, { ...e, clash_name_en: undefined }, 'en')).toContain('"field":"شرکت"');
  });
  it('null without names or for another reason', () => {
    expect(linkTakenText(t, { reason: 'link_single' }, 'fa')).toBeNull();
    expect(linkTakenText(t, { ...e, reason: 'required' }, 'fa')).toBeNull();
  });
  it('erpErrorText prefers the named sentence', () => {
    expect(erpErrorText(t, { code: 'invalid', ...e }, [], 'fa')).toMatch(/^errors\.link_taken/);
    expect(erpErrorText(t, { code: 'invalid', reason: 'link_single' }, [], 'fa')).toMatch(/^errors\.link_single/);
  });
});

describe('sub-form defaults', () => {
  const withDefaults = (): ErpForm => ({
    ...sub(),
    fields: [f({ id: 'name' }), f({ id: 'kind', type: 'single_select', config: { default: 'k1', options: [] } })],
    items: [{ t: 'field', field_id: 'name', required: false }, { t: 'field', field_id: 'kind', required: false }],
  } as unknown as ErpForm);
  it('addDraft starts the draft from the initial values', () => {
    const r = addDraft({}, [], multi, 'sf', 'n1', { kind: 'k1' });
    expect(r.drafts[0].values).toEqual({ kind: 'k1' });
    expect(addDraft({}, [], multi, 'sf', 'n2').drafts[0].values).toEqual({});
  });
  it('a draft holding only its defaults has no entries', () => {
    const s = withDefaults();
    expect(draftHasEntries(draft('n', { kind: 'k1' }), s)).toBe(false);
    expect(draftHasEntries(draft('n', { kind: 'k1', name: 'x' }), s)).toBe(true);
    expect(draftHasEntries(draft('n', { kind: 'k2' }), s)).toBe(true);
  });
  it('a cleared default counts as an entry', () => {
    expect(draftHasEntries(draft('n', { kind: null }), withDefaults())).toBe(true);
    expect(draftHasEntries(draft('n', { kind: [] }), withDefaults())).toBe(true);
  });
  it('without a child form, only non-empty values count', () => {
    expect(draftHasEntries(draft('n', { kind: 'k1' }))).toBe(true);
    expect(draftHasEntries(draft('n', {}))).toBe(false);
  });
  it('payload sends an explicit null for a cleared default', () => {
    const parent = { subforms: { sf: withDefaults() } } as unknown as ErpForm;
    const rows = newRowsPayload(parent, { lk: ['n1'] }, [draft('n1', { name: 'a', kind: null })], false);
    expect(rows[0].cells).toEqual({ name: 'a', kind: null });
    const keep = newRowsPayload(parent, { lk: ['n1'] }, [draft('n1', { name: 'a', kind: 'k1' })], false);
    expect(keep[0].cells).toEqual({ name: 'a', kind: 'k1' });
  });
});
