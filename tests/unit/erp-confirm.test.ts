import { createTranslator } from 'next-intl';
import { describe, expect, it, vi } from 'vitest';
import { confirmCopy, runWithConfirm, skippedLines } from '@/lib/erp/confirm';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { parseErpError } from '@/lib/erp/errors';
import type { ConfirmEntry, ConfirmPlan, ErpField, ErpResult } from '@/lib/erp/types';
import en from '@/messages/en.json';
import fa from '@/messages/fa.json';

const tr = (locale: 'en' | 'fa') =>
  createTranslator({ locale, messages: locale === 'en' ? en : fa, namespace: 'erp' }) as unknown as (k: string, v?: Record<string, string | number>) => string;

const entry = (over: Partial<ConfirmEntry> = {}): ConfirmEntry => ({
  rule: { name_fa: null, name_en: 'Bid creates the sales' }, why: 'reached',
  source: { table: { name_fa: 'استعلام‌ها', name_en: 'Inquiries' }, auto_no: 8990, title: 'Pars Refinery' },
  trigger: { field: { name_fa: 'وضعیت', name_en: 'Status' }, value: { name_fa: 'مناقصه', name_en: 'Bid' } },
  target: { name_fa: 'فروش', name_en: 'Sales' }, names: ['Pars Refinery – pumps', 'Pars Refinery – spare valves'], notes: [], ...over,
});
const plan = (...creates: ConfirmEntry[]): ConfirmPlan => ({ token: 'tok', creates });

describe('confirmCopy', () => {
  it('names the table in the title and builds the spec example (en)', () => {
    const c = confirmCopy(tr('en'), plan(entry()), 'en');
    expect(c.title).toBe('Create 2 entries in Sales?');
    expect(c.groups).toEqual([{ line: 'Inquiries #8990: setting Status to “Bid” will create:', names: entry().names, notes: [], finished: [] }]);
    expect(c.footer).toBe("You can't undo this from Inquiries.");
    expect(c.button).toBe('Create 2 entries');
  });
  it('a rule that waits for a moment says what was done to the field', () => {
    const at = (on: 'filled' | 'changed' | 'cleared', op?: 'update') =>
      confirmCopy(tr('en'), plan(entry({ op, trigger: { field: { name_fa: null, name_en: 'Deadline' }, value: null, on } })), 'en').groups[0].line;
    expect(at('filled')).toBe('Inquiries #8990: filling in Deadline will create:');
    expect(at('cleared')).toBe('Inquiries #8990: clearing Deadline will create:');
    expect(at('changed', 'update')).toBe('Inquiries #8990: changing Deadline will change:');
  });
  it('finished rows left alone: one line per table, no name twice', () => {
    const target = { name_fa: 'فروش', name_en: 'Sales' };
    const skipped = [{ target, names: ['2 pumps', ''] }, { target, names: ['2 pumps', '12 wellheads'] }];
    expect(skippedLines(tr('en'), skipped, 'en')).toEqual(['Not changed in Sales, because already finished: 2 pumps, Untitled row, 12 wellheads']);
    expect(skippedLines(tr('fa'), skipped.slice(1), 'fa')).toEqual(['در فروش تغییر نکرد، چون تمام شده است: 2 pumps، 12 wellheads']);
  });
  it('keeps a Farsi-only option visible in an English confirmation', () => {
    const opt = { name_fa: 'مناقصه', name_en: null };
    const e = entry({ trigger: { field: entry().trigger.field, value: opt } });
    expect(confirmCopy(tr('en'), plan(e), 'en').groups[0].line).toContain('مناقصه');
  });
  it('one entry: singular', () => {
    const c = confirmCopy(tr('en'), plan(entry({ names: ['A'] })), 'en');
    expect(c.title).toBe('Create 1 entry in Sales?');
    expect(c.button).toBe('Create 1 entry');
  });
  it('farsi digits and names', () => {
    const c = confirmCopy(tr('fa'), plan(entry()), 'fa');
    expect(c.title).toContain('۲');
    expect(c.title).toContain('فروش');
    expect(c.groups[0].line).toContain('۸۹۹۰');
    expect(c.groups[0].line).toContain('مناقصه');
  });
  it('a title without a table when the targets differ; names say where they go', () => {
    const other = entry({ target: { name_fa: null, name_en: 'Offers' }, names: ['X'] });
    const c = confirmCopy(tr('en'), plan(entry({ names: ['A'] }), other), 'en');
    expect(c.title).toBe('Create 2 entries?');
    expect(c.groups).toHaveLength(1);
    expect(c.groups[0].names).toEqual(['A (in Sales)', 'X (in Offers)']);
  });
  it('one group per source row; the row without an auto-number is named by its title', () => {
    const second = entry({ source: { table: { name_fa: null, name_en: 'Inquiries' }, auto_no: null, title: 'Kavian' }, names: ['K1'] });
    const c = confirmCopy(tr('en'), plan(entry(), second), 'en');
    expect(c.groups).toHaveLength(2);
    expect(c.groups[1].line).toContain('Inquiries “Kavian”');
    expect(c.title).toBe('Create 3 entries in Sales?');
  });
  it('why names has its own line; a yes/no trigger reads yes or no', () => {
    const names = entry({ why: 'names', names: ['New one'] });
    const c = confirmCopy(tr('en'), plan(entry(), names), 'en');
    expect(c.groups).toHaveLength(2);
    expect(c.groups[1].line).toContain('new names');
    const yes = confirmCopy(tr('en'), plan(entry({ trigger: { field: { name_fa: null, name_en: 'Won' }, value: true } })), 'en');
    expect(yes.groups[0].line).toContain('“Yes”');
  });
  it('lists notes once', () => {
    const note = { k: 'no_option' as const, field: { name_fa: null, name_en: 'Priority' }, value: 'Urgent' };
    const c = confirmCopy(tr('en'), plan(entry({ notes: [note] }), entry({ notes: [note, { k: 'inactive_person', field: { name_fa: null, name_en: 'Owner' }, value: 'Ali' }] })), 'en');
    expect(c.groups[0].notes).toEqual([
      'Priority: “Urgent” is not in that list, so it stays empty.', 'Owner: Ali is no longer active, so they are left out.']);
  });
  it('updates have their own words; a finished row is named as left alone', () => {
    const up = entry({ op: 'update', names: ['Sale 1'], notes: [{ k: 'finished', value: 'Sale 2' }] });
    const c = confirmCopy(tr('en'), plan(up), 'en');
    expect(c.title).toMatch(/^Change 1 entry in /);
    expect(c.button).toBe('Change 1 entry');
    expect(c.groups[0].line).toContain('will change:');
    expect(c.groups[0].notes).toEqual([]);
    expect(c.groups[0].finished).toEqual(['“Sale 2” is already finished, so it stays as it is.']);
    const both = confirmCopy(tr('en'), plan(up, entry()), 'en');
    expect([both.title, both.button]).toEqual(['Create and change entries?', 'Create and change']);
    expect(both.groups.map((g) => g.line.includes('will change:'))).toEqual([true, false]);
    expect(confirmCopy(tr('fa'), plan(up), 'fa').title).toContain('تغییر کند؟');
  });
  it('several source tables: the footer does not name one', () => {
    const other = entry({ source: { table: { name_fa: null, name_en: 'Offers' }, auto_no: 1, title: '' } });
    expect(confirmCopy(tr('en'), plan(entry(), other), 'en').footer).toBe("You can't undo this here.");
  });
});

describe('runWithConfirm', () => {
  const ok = (v: number): ErpResult<number> => ({ ok: true, data: v });
  const asks = (p: ConfirmPlan): ErpResult<number> => ({ ok: false, code: 'confirm', plan: p });

  it('confirmed: repeats the save with the token', async () => {
    const run = vi.fn().mockResolvedValueOnce(asks(plan(entry()))).mockResolvedValueOnce(ok(1));
    const ask = vi.fn().mockResolvedValue(true);
    expect(await runWithConfirm(run, ask)).toEqual(ok(1));
    expect(run.mock.calls.map((c) => c[0])).toEqual([null, 'tok']);
    expect(ask).toHaveBeenCalledTimes(1);
  });
  it('cancelled: no second request', async () => {
    const run = vi.fn().mockResolvedValue(asks(plan(entry())));
    expect(await runWithConfirm(run, async () => false)).toEqual({ ok: false, code: 'cancelled' });
    expect(run).toHaveBeenCalledTimes(1);
  });
  it('a changed plan is asked twice and the second token is sent', async () => {
    const run = vi.fn()
      .mockResolvedValueOnce(asks({ token: 'one', creates: [entry()] }))
      .mockResolvedValueOnce(asks({ token: 'two', creates: [entry({ names: ['Only'] })] }))
      .mockResolvedValueOnce(ok(2));
    const ask = vi.fn().mockResolvedValue(true);
    expect(await runWithConfirm(run, ask)).toEqual(ok(2));
    expect(run.mock.calls.map((c) => c[0])).toEqual([null, 'one', 'two']);
    expect(ask).toHaveBeenCalledTimes(2);
  });
  it('passes other results on without asking', async () => {
    const ask = vi.fn();
    const err: ErpResult<number> = { ok: false, code: 'invalid', reason: 'required' };
    expect(await runWithConfirm(async () => err, ask)).toEqual(err);
    expect(ask).not.toHaveBeenCalled();
  });
  it('a thrown request error is passed on, not turned into a cancel', async () => {
    await expect(runWithConfirm(async () => { throw new Error('network'); }, async () => true)).rejects.toThrow('network');
  });
  it('an error thrown on the repeat is passed on', async () => {
    const run = vi.fn().mockResolvedValueOnce(asks(plan(entry()))).mockRejectedValueOnce(new Error('lost'));
    await expect(runWithConfirm(run, async () => true)).rejects.toThrow('lost');
  });
  it('the same token coming back ends the loop with the error', async () => {
    const p = { token: 'same', creates: [entry()] };
    const run = vi.fn().mockResolvedValue(asks(p));
    const r = await runWithConfirm(run, async () => true);
    expect(r.ok).toBe(false);
    expect(run).toHaveBeenCalledTimes(2);
  });
});

describe('parseErpError: confirm and automation', () => {
  it('message erp: confirm gives the plan', () => {
    const p = plan(entry());
    expect(parseErpError({ message: 'erp: confirm', code: 'PT409', details: JSON.stringify(p) })).toEqual({ code: 'confirm', plan: p });
    expect(parseErpError({ message: 'erp: confirm', code: 'PT409' })).toEqual({ code: 'confirm' });
  });
  it('reads cause (recursively) and cause_field', () => {
    const e = parseErpError({
      message: 'erp: invalid input',
      details: JSON.stringify({ reason: 'automation', names: ['R'], cause: { reason: 'required', field_id: 'f1', cause: { reason: 'too_long' } },
        cause_field: { name_fa: null, name_en: 'Customer' } }),
    });
    expect(e.reason).toBe('automation');
    expect(e.cause).toEqual({ code: 'invalid', reason: 'required', field_id: 'f1', cause: { code: 'invalid', reason: 'too_long' } });
    expect(e.cause_field).toEqual({ name_fa: null, name_en: 'Customer' });
  });
});

describe('erpErrorText: automation and #work', () => {
  const t = tr('en');
  it('rule name plus the cause sentence, the field named from cause_field', () => {
    const text = erpErrorText(t, {
      code: 'invalid', reason: 'automation', names: ['Bid creates the sales'],
      cause: { code: 'invalid', reason: 'rule_fill', field_id: 'x' }, cause_field: { name_fa: null, name_en: 'Customer' },
    }, [], 'en');
    expect(text).toBe('“Bid creates the sales” could not run: This value can\'t go into Customer. Pick another one.');
  });
  it('a cause without a field name falls back', () => {
    const text = erpErrorText(t, { code: 'invalid', reason: 'automation', names: ['R'], cause: { code: 'forbidden' } }, [], 'en');
    expect(text).toContain('“R” could not run: ');
  });
  it('a names entry ending in #work reads as Assigned work', () => {
    const text = erpErrorText(t, { code: 'invalid', reason: 'in_use', names: ['Sales › #work', 'Plain'] }, [], 'en');
    expect(text).toContain('Sales › Assigned work');
    expect(text).toContain('Plain');
    expect(text).not.toContain('#work');
  });
  it('rule_keep names the field', () => {
    const city: ErpField = { id: 'c1', table_id: 't', type: 'city', name_fa: null, name_en: 'Town', config: {}, position: 0, active: true };
    expect(erpErrorText(t, { code: 'invalid', reason: 'rule_keep', field_id: 'c1' }, [city], 'en')).toContain('Town');
  });
  it('new reasons have text in both languages', () => {
    for (const r of ['too_many_names', 'name_twice', 'name_used', 'automation', 'row_needs_name', 'rule_trigger', 'rule_link', 'rule_link_single',
      'rule_fill', 'rule_money', 'rule_chain', 'rule_default', 'rule_keep', 'rule_empty', 'too_many_rules', 'bad_work']) {
      expect((en.erp.errors as Record<string, string>)[r]).toBeTruthy();
      expect((fa.erp.errors as Record<string, string>)[r]).toBeTruthy();
    }
  });
});
