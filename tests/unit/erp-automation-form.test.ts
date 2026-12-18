import { describe, expect, it } from 'vitest';
import { canKeep, compatibleSources, emptyAutomation, firstTriggerValues, isWatchable, setFillLine, validateAutomation } from '@/lib/erp/automationForm';
import type { AutomationInput, ErpField, FieldType, ListOption } from '@/lib/erp/types';

const opt = (id: string, active = true): ListOption => ({ id, name_fa: id, name_en: id, color: 'gray', active });
const f = (id: string, type: FieldType, config: ErpField['config'] = {}, over: Partial<ErpField> = {}): ErpField => ({
  id, table_id: 't', type, name_fa: null, name_en: id, config, position: 0, active: true, ...over,
});

// Source table S: status list, names, a back link, customer text, contacts, owner people, due date, an amount with a currency.
const SOURCE = [
  f('status', 'single_select', { options: [opt('bid'), opt('lost'), opt('old', false)] }),
  f('won', 'checkbox'),
  f('names', 'names'),
  f('back', 'link', { target_table_id: 'T', reverse_field_id: 'tlink', multiple: true }),
  f('back1', 'link', { target_table_id: 'T', reverse_field_id: 'tlink', multiple: false }),
  f('customer', 'text'), f('no', 'auto_number'), f('note', 'long_text'),
  f('owner', 'person', {}), f('team', 'person', { multiple: true }),
  f('due', 'date'), f('amt', 'money', { currency_field_id: 'cur' }), f('cur', 'currency'),
  f('prov', 'province'), f('city', 'city', { province_field_id: 'prov' }),
  f('lk', 'lookup'), f('cat', 'link', { target_table_id: 'X' }),
];
const TARGET = [
  f('title', 'text'), f('tlink', 'link', { target_table_id: 'S', reverse_field_id: 'back' }),
  f('tcustomer', 'text'), f('tnote', 'long_text'), f('tdue', 'date'), f('towner', 'person'), f('tteam', 'person', { multiple: true }),
  f('tamt', 'money', { currency_field_id: 'tcur' }), f('tcur', 'currency'), f('tprov', 'province'), f('tcity', 'city', { province_field_id: 'tprov' }),
  f('tauto', 'auto_number'), f('tflag', 'checkbox'), f('tstatus', 'single_select', { options: [opt('a'), opt('b', false)] }),
  f('tcat', 'link', { target_table_id: 'X' }), f('tother', 'link', { target_table_id: 'Y' }),
  f('retired', 'text', {}, { active: false }),
];

const create = (over: Partial<AutomationInput['action']> = {}, top: Partial<AutomationInput> = {}): AutomationInput => ({
  ...emptyAutomation('S', 'create'), name_en: 'Bid creates', trigger: { field_id: 'status', values: ['bid'] },
  action: { target_table_id: 'T', link_field_id: 'tlink', names_field_id: null, fills: [], ...over }, ...top,
});
const fill = (a: AutomationInput) => validateAutomation(a, SOURCE, a.kind !== 'fill' ? TARGET : null);
const withFill = (field_id: string, from: AutomationInput['action']['fills'][number]['from']) => create({ fills: [{ field_id, from }] });

describe('emptyAutomation', () => {
  it('starts with asking on and nothing filled', () => {
    const a = emptyAutomation('S', 'create');
    expect(a).toMatchObject({ table_id: 'S', kind: 'create', ask: true, name_en: '' });
    expect(a.action.fills).toEqual([]);
    expect(emptyAutomation('S', 'fill').kind).toBe('fill');
  });
});

describe('keep up to date', () => {
  const copy = (id: string, src: string, keep = false) => ({ field_id: id, from: [{ t: 'field' as const, field_id: src }], ...(keep ? { keep } : {}) });
  it('only copies can be kept', () => {
    expect(canKeep(copy('tdue', 'due'))).toBe(true);
    expect(canKeep({ field_id: 'title', from: [{ t: 'name' }] })).toBe(true);
    expect(canKeep({ field_id: 'tdue', from: [{ t: 'today' }] })).toBe(false);
    expect(canKeep({ field_id: 'tteam', from: [{ t: 'field', field_id: 'team' }, { t: 'actor' }] })).toBe(false);
    expect(canKeep({ field_id: 'title', from: [{ t: 'fixed', value: 'x' }] })).toBe(false);
  });
  it('an amount and its currency switch together; changing the source to a fixed value drops it', () => {
    const fills = [copy('tamt', 'amt'), copy('tcur', 'cur'), copy('tdue', 'due')];
    const on = setFillLine(fills, 0, { ...fills[0], keep: true }, TARGET);
    expect(on.map((x) => !!x.keep)).toEqual([true, true, false]);
    expect(fill(create({ fills: on }))).toEqual({});
    expect(setFillLine(on, 1, { ...on[1], keep: false }, TARGET).map((x) => !!x.keep)).toEqual([false, false, false]);
    expect(setFillLine([copy('title', 'customer', true)], 0, { field_id: 'title', from: [{ t: 'fixed', value: 'x' }], keep: true }, TARGET)[0].keep).toBeUndefined();
  });
  it('a split pair is refused', () => {
    expect(fill(create({ fills: [copy('tamt', 'amt', true), copy('tcur', 'cur')] }))['fill.tamt']).toBe('rule_keep');
  });
});

describe('update rules', () => {
  const update = (fills: AutomationInput['action']['fills']): AutomationInput => ({
    ...create(), kind: 'update', action: { target_table_id: 'T', link_field_id: 'tlink', fills } });
  it('need a field to fill; the created name and keep do not apply', () => {
    expect(fill(update([{ field_id: 'tstatus', from: [{ t: 'fixed', value: 'a' }] }]))).toEqual({});
    expect(fill(update([])).fills).toBe('rule_empty');
    expect(fill(update([{ field_id: 'title', from: [{ t: 'name' }] }]))['fill.title']).toBe('rule_fill');
    expect(fill(update([{ field_id: 'tdue', keep: true, from: [{ t: 'field', field_id: 'due' }] }]))['fill.tdue']).toBe('rule_keep');
    expect(fill({ ...emptyAutomation('S', 'fill'), name_en: 'x', trigger: { field_id: 'status', values: ['bid'] } }).fills).toBe('rule_empty');
  });
});

describe('validateAutomation: name, trigger', () => {
  it('a good create rule has no problems', () => {
    expect(fill(create())).toEqual({});
    expect(fill(create({ names_field_id: 'names' }))).toEqual({});
  });
  it('name is required and short', () => {
    expect(fill(create({}, { name_en: '  ' })).name_en).toBe('name_required');
    expect(fill(create({}, { name_en: 'x'.repeat(81) })).name_en).toBe('too_long');
  });
  it('trigger: active single list or yes/no, active options, at least one', () => {
    const t = (field_id: string, values: string[] | boolean) => fill(create({}, { trigger: { field_id, values } })).trigger;
    expect(t('status', ['bid', 'lost'])).toBeUndefined();
    expect(t('won', true)).toBeUndefined();
    expect(t('won', false)).toBeUndefined();
    expect(t('status', [])).toBe('rule_trigger');
    expect(t('status', ['old'])).toBe('rule_trigger');
    expect(t('status', ['nope'])).toBe('rule_trigger');
    expect(t('status', true)).toBe('rule_trigger');
    expect(t('won', ['bid'])).toBe('rule_trigger');
    expect(t('customer', ['bid'])).toBe('rule_trigger');
    expect(t('missing', ['bid'])).toBe('rule_trigger');
    expect(validateAutomation(create(), SOURCE.map((x) => (x.id === 'status' ? { ...x, active: false } : x)), TARGET).trigger).toBe('rule_trigger');
  });
});

describe('rules on any field', () => {
  const t = (field_id: string, values: AutomationInput['trigger']['values'], src = SOURCE) =>
    validateAutomation(create({}, { trigger: { field_id, values } }), src, TARGET).trigger;
  it('every field people fill in can start a rule; calculated and automatic ones cannot', () => {
    expect(SOURCE.filter((x) => !isWatchable(x)).map((x) => x.id)).toEqual(['no', 'lk']);
    for (const m of ['filled', 'changed', 'cleared'] as const) {
      for (const id of ['customer', 'due', 'owner', 'amt', 'names', 'cat', 'city', 'status']) expect(t(id, m)).toBeUndefined();
      expect(t('no', m)).toBe('rule_trigger');
      expect(t('won', m)).toBe('rule_trigger');
    }
    expect(t('due', true)).toBe('rule_trigger');
  });
  it('a create rule on "filled" refuses a field with a default', () => {
    const src = SOURCE.map((x) => (x.id === 'status' ? { ...x, config: { ...x.config, default: 'bid' } } : x));
    expect(t('status', 'filled', src)).toBe('rule_default');
    expect(t('status', 'changed', src)).toBeUndefined();
  });
  it('a newly picked field starts with something that fits it', () => {
    const of = (id: string) => firstTriggerValues(SOURCE.find((x) => x.id === id));
    expect([of('status'), of('won'), of('due'), of('missing')]).toEqual([[], true, 'filled', []]);
  });
});

describe('validateAutomation: target, link, names', () => {
  it('a create rule needs a target table', () => {
    expect(validateAutomation(create({ target_table_id: undefined }), SOURCE, null).target).toBe('rule_link');
  });
  it('the link is an active link on the target that points back to this table', () => {
    expect(fill(create({ link_field_id: undefined })).link).toBe('rule_link');
    expect(fill(create({ link_field_id: 'tother' })).link).toBe('rule_link');
    expect(fill(create({ link_field_id: 'tcustomer' })).link).toBe('rule_link');
    expect(fill(create({ link_field_id: 'nope' })).link).toBe('rule_link');
  });
  it('the link cannot be filled by the rule itself', () => {
    expect(fill(withFill('tlink', [{ t: 'field', field_id: 'back' }])).link).toBe('rule_link');
  });
  it('names_field_id must be an active names field of the source', () => {
    expect(fill(create({ names_field_id: 'customer' })).names).toBe('rule_trigger');
    expect(fill(create({ names_field_id: 'missing' })).names).toBe('rule_trigger');
  });
  it('with a name list the source-side link must allow several', () => {
    const singleBack = TARGET.map((x) => (x.id === 'tlink' ? { ...x, config: { target_table_id: 'S', reverse_field_id: 'back1' } } : x));
    const a = create({ names_field_id: 'names' });
    expect(validateAutomation(a, SOURCE, singleBack).link).toBe('rule_link_single');
    expect(validateAutomation({ ...a, action: { ...a.action, names_field_id: null } }, SOURCE, singleBack).link).toBeUndefined();
  });
});

describe('validateAutomation: fills', () => {
  it('copies the same type and any text or auto-number into text / long text', () => {
    expect(fill(withFill('tcustomer', [{ t: 'field', field_id: 'customer' }]))).toEqual({});
    expect(fill(withFill('tcustomer', [{ t: 'field', field_id: 'no' }]))).toEqual({});
    expect(fill(withFill('tnote', [{ t: 'field', field_id: 'customer' }]))).toEqual({});
    expect(fill(withFill('tdue', [{ t: 'field', field_id: 'due' }]))).toEqual({});
    expect(fill(withFill('tdue', [{ t: 'field', field_id: 'customer' }]))['fill.tdue']).toBe('rule_fill');
    expect(fill(withFill('tcustomer', [{ t: 'field', field_id: 'due' }]))['fill.tcustomer']).toBe('rule_fill');
    expect(fill(withFill('tcustomer', [{ t: 'field', field_id: 'lk' }]))['fill.tcustomer']).toBe('rule_fill');
    expect(fill(withFill('tcustomer', [{ t: 'field', field_id: 'names' }]))['fill.tcustomer']).toBe('rule_fill');
  });
  it('links copy only when both point to the same table', () => {
    expect(fill(withFill('tcat', [{ t: 'field', field_id: 'cat' }]))).toEqual({});
    expect(fill(withFill('tother', [{ t: 'field', field_id: 'cat' }]))['fill.tother']).toBe('rule_fill');
  });
  it('targets must be active, writable and filled once; never a name list or auto columns', () => {
    expect(fill(withFill('retired', [{ t: 'fixed', value: 'x' }]))['fill.retired']).toBe('rule_fill');
    expect(fill(withFill('tauto', [{ t: 'fixed', value: 3 }]))['fill.tauto']).toBe('rule_fill');
    expect(fill(withFill('missing', [{ t: 'fixed', value: 'x' }]))['fill.missing']).toBe('rule_fill');
    const twice = create({ fills: [{ field_id: 'tcustomer', from: [{ t: 'fixed', value: 'a' }] }, { field_id: 'tcustomer', from: [{ t: 'fixed', value: 'b' }] }] });
    expect(fill(twice)['fill.tcustomer']).toBe('rule_fill');
    expect(fill(withFill('tcustomer', []))['fill.tcustomer']).toBe('rule_fill');
  });
  it('a names field is not a fill target (even in a fill rule)', () => {
    const a: AutomationInput = { ...emptyAutomation('S', 'fill'), name_en: 'f', trigger: { field_id: 'status', values: ['bid'] },
      action: { fills: [{ field_id: 'names', from: [{ t: 'fixed', value: 'x' }] }] } };
    expect(validateAutomation(a, SOURCE, null)['fill.names']).toBe('rule_fill');
  });
  it('several sources only into a person field with several', () => {
    const two = [{ t: 'actor' } as const, { t: 'field', field_id: 'team' } as const];
    expect(fill(withFill('tteam', two))).toEqual({});
    expect(fill(withFill('towner', [{ t: 'actor' }, { t: 'actor' }]))['fill.towner']).toBe('rule_fill');
    expect(fill(withFill('tcustomer', [{ t: 'fixed', value: 'a' }, { t: 'fixed', value: 'b' }]))['fill.tcustomer']).toBe('rule_fill');
  });
  it('several people cannot go into a single person or link', () => {
    expect(fill(withFill('towner', [{ t: 'field', field_id: 'team' }]))['fill.towner']).toBe('rule_fill');
    expect(fill(withFill('towner', [{ t: 'field', field_id: 'owner' }]))).toEqual({});
  });
  it('actor into a person, today into a date, name into text in a create rule only', () => {
    expect(fill(withFill('towner', [{ t: 'actor' }]))).toEqual({});
    expect(fill(withFill('tcustomer', [{ t: 'actor' }]))['fill.tcustomer']).toBe('rule_fill');
    expect(fill(withFill('tdue', [{ t: 'today' }]))).toEqual({});
    expect(fill(withFill('tcustomer', [{ t: 'today' }]))['fill.tcustomer']).toBe('rule_fill');
    expect(fill(withFill('title', [{ t: 'name' }]))).toEqual({});
    expect(fill(withFill('tdue', [{ t: 'name' }]))['fill.tdue']).toBe('rule_fill');
    const inFill: AutomationInput = { ...emptyAutomation('S', 'fill'), name_en: 'f', trigger: { field_id: 'status', values: ['bid'] },
      action: { fills: [{ field_id: 'customer', from: [{ t: 'name' }] }] } };
    expect(validateAutomation(inFill, SOURCE, null)['fill.customer']).toBe('rule_fill');
  });
  it('fixed values pass the field own editor, are not empty, never go into links', () => {
    expect(fill(withFill('tstatus', [{ t: 'fixed', value: 'a' }]))).toEqual({});
    expect(fill(withFill('tstatus', [{ t: 'fixed', value: 'b' }]))['fill.tstatus']).toBe('rule_fill');
    expect(fill(withFill('tstatus', [{ t: 'fixed', value: 'zz' }]))['fill.tstatus']).toBe('rule_fill');
    expect(fill(withFill('tcustomer', [{ t: 'fixed', value: '  ' }]))['fill.tcustomer']).toBe('rule_fill');
    expect(fill(withFill('tflag', [{ t: 'fixed', value: false }]))).toEqual({});
    expect(fill(withFill('tflag', [{ t: 'fixed', value: true }]))).toEqual({});
    expect(fill(withFill('tdue', [{ t: 'fixed', value: '2026-02-30' }]))['fill.tdue']).toBe('rule_fill');
    expect(fill(withFill('tdue', [{ t: 'fixed', value: '2026-02-20' }]))).toEqual({});
    expect(fill(withFill('tcat', [{ t: 'fixed', value: ['x'] }]))['fill.tcat']).toBe('rule_fill');
  });
  it('money needs its currency copied by the same rule', () => {
    const money = { field_id: 'tamt', from: [{ t: 'field', field_id: 'amt' } as const] };
    expect(fill(create({ fills: [money] }))['fill.tamt']).toBe('rule_money');
    expect(fill(create({ fills: [money, { field_id: 'tcur', from: [{ t: 'field', field_id: 'cur' }] }] }))).toEqual({});
    expect(fill(create({ fills: [money, { field_id: 'tcur', from: [{ t: 'fixed', value: { c: 'usd', r: null } }] }] }))['fill.tamt']).toBe('rule_money');
  });
  it('a city fill needs its province filled by the same rule', () => {
    const city = { field_id: 'tcity', from: [{ t: 'field', field_id: 'city' } as const] };
    expect(fill(create({ fills: [city] }))['fill.tcity']).toBe('rule_fill');
    expect(fill(create({ fills: [city, { field_id: 'tprov', from: [{ t: 'field', field_id: 'prov' }] }] }))).toEqual({});
  });
  it('rejects a field copied into itself', () => {
    const a: AutomationInput = { ...emptyAutomation('S', 'fill'), name_en: 'f', trigger: { field_id: 'won', values: true },
      action: { fills: [{ field_id: 'due', from: [{ t: 'field', field_id: 'due' }] }] } };
    expect(validateAutomation(a, SOURCE, null)['fill.due']).toBe('rule_fill');
  });
  it('a fill rule writes into the source table', () => {
    const a: AutomationInput = { ...emptyAutomation('S', 'fill'), name_en: 'f', trigger: { field_id: 'won', values: true },
      action: { fills: [{ field_id: 'due', from: [{ t: 'today' }] }, { field_id: 'owner', from: [{ t: 'actor' }] }] } };
    expect(validateAutomation(a, SOURCE, null)).toEqual({});
  });
});

describe('compatibleSources', () => {
  const ids = (target: string) => compatibleSources(TARGET.find((x) => x.id === target)!, SOURCE).map((x) => x.id);
  it('text takes text types and auto-number', () => {
    expect(ids('tcustomer')).toEqual(['customer', 'no', 'note']);
  });
  it('same type only elsewhere', () => {
    expect(ids('tdue')).toEqual(['due']);
    expect(ids('towner')).toEqual(['owner']);
    expect(ids('tteam')).toEqual(['owner', 'team']);
    expect(ids('tamt')).toEqual(['amt']);
    expect(ids('tcity')).toEqual(['city']);
  });
  it('links to the same table only; nothing computed or a name list', () => {
    expect(ids('tcat')).toEqual(['cat']);
    expect(ids('tother')).toEqual([]);
    expect(ids('tauto')).toEqual([]);
  });
  it('skips retired source fields and the field itself', () => {
    const src = SOURCE.map((x) => (x.id === 'customer' ? { ...x, active: false } : x));
    expect(compatibleSources(TARGET[2], src).map((x) => x.id)).toEqual(['no', 'note']);
    expect(compatibleSources(SOURCE[5], SOURCE).map((x) => x.id)).toEqual(['no', 'note']);
  });
});
