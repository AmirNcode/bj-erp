import { describe, expect, it } from 'vitest';
import { parseCellInput } from '@/lib/erp/cellInput';
import { erpDay, displayCell, formatDuration, formatErpTime, formatPercent } from '@/lib/erp/format';
import { applyPrefsChange, visibleFields } from '@/lib/erp/prefs';
import { cellErrorText, erpErrorText, typeTargets } from '@/lib/erp/fieldForm';
import { TYPE_KEYWORDS, filterTypes } from '@/lib/erp/fieldTypes';
import { rollupDisplay } from '@/lib/erp/links';
import { emptyPrefs } from '@/lib/erp/query';
import type { ErpField, FieldType } from '@/lib/erp/types';
import en from '@/messages/en.json';
import fa from '@/messages/fa.json';

const f = (type: FieldType, config: ErpField['config'] = {}, over: Partial<ErpField> = {}): ErpField => ({
  id: type, table_id: 't', type, name_fa: type, name_en: type, config, position: 0, active: true, ...over,
});
const val = (type: FieldType, raw: string | null, config: ErpField['config'] = {}) => parseCellInput(f(type, config), raw);

describe('parse', () => {
  it('parse_email', () => {
    expect(val('email', ' Ali@Example.com ')).toEqual({ value: 'Ali@Example.com' });
    expect(val('email', '  ')).toEqual({ value: null });
    for (const bad of ['ali@', 'a b@x.io', 'ali@x']) expect(val('email', bad)).toEqual({ error: 'bad_email' });
  });
  it('parse_url_scheme_added', () => {
    expect(val('url', 'example.com')).toEqual({ value: 'https://example.com' });
    expect(val('url', 'example.com:8080/x')).toEqual({ value: 'https://example.com:8080/x' });
    expect(val('url', 'localhost:3000')).toEqual({ value: 'https://localhost:3000' });
    expect(val('url', 'HTTP://A.io')).toEqual({ value: 'HTTP://A.io' });
  });
  it('parse_url_refused', () => {
    for (const bad of ['javascript:alert(1)', 'JAVASCRIPT:alert(1)', ' data:text/html,x', 'ftp://x.io', 'mailto:a@b.io', 'http://', 'https://a b.io']) {
      expect(val('url', bad)).toEqual({ error: 'bad_url' });
    }
  });
  it('parse_phone_persian', () => {
    expect(val('phone', '۰۹۱۲ ۳۴۵ ۶۷۸۹')).toEqual({ value: '0912-345-6789' });
    expect(val('phone', '+98 (21) 1234-5678')).toEqual({ value: '+98-21-1234-5678' });
    for (const bad of ['123', '12a45', '++98 1234']) expect(val('phone', bad)).toEqual({ error: 'bad_phone' });
  });
  it('parse_percent_persian', () => {
    expect(val('percent', '۱۲٫۵٪', { decimals: 1 })).toEqual({ value: 0.125 });
    expect(val('percent', '12.5 %')).toEqual({ value: 0.125 });
    expect(val('percent', '-5')).toEqual({ value: -0.05 });
    expect(val('percent', '12.34')).toEqual({ value: 0.1234 });
    expect(val('percent', 'abc')).toEqual({ error: 'bad_percent' });
  });
  it('parse_duration_hmm', () => {
    expect(val('duration', '۱:۳۰')).toEqual({ value: 90 });
    expect(val('duration', '2')).toEqual({ value: 120 });
    for (const bad of ['1:75', '1.5', '-1']) expect(val('duration', bad)).toEqual({ error: 'bad_duration' });
  });
  it('parse_rating', () => {
    expect(val('rating', '4')).toEqual({ value: 4 });
    expect(val('rating', '6')).toEqual({ error: 'bad_rating' });
    expect(val('rating', '6', { max: 8 })).toEqual({ value: 6 });
    expect(val('rating', '0')).toEqual({ error: 'bad_rating' });
    expect(val('rating', '')).toEqual({ value: null });
  });
  it('parse_automatic_refused', () => {
    expect(val('created_at', 'x')).toEqual({ error: 'bad_value' });
  });
});

describe('format', () => {
  it('format_time_jalali_offset', () => {
    expect(formatErpTime('2026-12-09T21:00:00Z', 'en')).toBe('1405-09-19 00:30:00');
    expect(formatErpTime('2026-12-09T21:00:00Z', 'fa')).toBe('۱۴۰۵-۰۹-۱۹ ۰۰:۳۰:۰۰');
    expect(formatErpTime('garbage', 'en')).toBe('garbage');
  });
  it('erp_day', () => expect(erpDay('2026-12-09T21:00:00Z')).toBe('2026-12-10'));
  it('format_percent', () => {
    expect(formatPercent(0.125, 1, 'en')).toBe('12.5%');
    expect(formatPercent(0.125, 1, 'fa')).toBe('۱۲٫۵٪');
  });
  it('format_duration', () => {
    expect(formatDuration(90, 'en')).toBe('1:30');
    expect(formatDuration(5, 'en')).toBe('0:05');
  });
  it('display_created_by_unknown', () => {
    const uuid = '11111111-1111-1111-1111-111111111111';
    const ctx = { locale: 'en' as const, people: { [uuid]: { id: uuid, full_name: 'Ali', active: true } }, currencies: [], places: null };
    expect(displayCell(f('created_by'), '22222222-2222-2222-2222-222222222222', ctx)).toBe('');
    expect(displayCell(f('created_by'), uuid, ctx)).toBe('Ali');
    expect(displayCell(f('created_by'), 'Ali', ctx)).toBe('Ali');
    expect(displayCell(f('rating', { max: 5 }), 4, ctx)).toBe('★★★★☆');
  });
  it('rollup_display_percent', () => {
    const ctx = { locale: 'en' as const, people: {}, currencies: [], places: null };
    expect(rollupDisplay(f('rollup', { fn: 'avg', decimals: 1 }), 0.125, f('percent'), ctx)).toEqual({ main: '12.5%' });
    expect(rollupDisplay(f('rollup', { fn: 'sum' }), 90, f('duration'), ctx)).toEqual({ main: '1:30' });
    expect(rollupDisplay(f('rollup', { fn: 'count_filled' }), 3, f('percent'), ctx)).toEqual({ main: '3' });
  });
});

describe('prefs', () => {
  const fields = [
    f('text', {}, { id: 'p', position: 0 }), f('number', {}, { id: 'n', position: 1 }),
    f('created_at', {}, { id: 'c', position: 2 }), f('updated_by', {}, { id: 'u', position: 3 }),
  ];
  it('visible_old_prefs_without_shown', () => {
    const old = { sort: [], filter: { mode: 'and' as const, conds: [] }, hidden: [], widths: {} };
    expect(visibleFields(fields, old, 'p').map((x) => x.id)).toEqual(['p', 'n']);
  });
  it('visible_shown', () => {
    expect(visibleFields(fields, { ...emptyPrefs(), shown: ['u'] }, 'p').map((x) => x.id)).toEqual(['p', 'n', 'u']);
  });
  it('hide_toggle_automatic', () => {
    const a = applyPrefsChange({ ...emptyPrefs(), hidden: ['n'] }, { kind: 'hide_toggle', field: 'c', automatic: true });
    expect(a.shown).toEqual(['c']);
    expect(a.hidden).toEqual(['n']);
    expect(applyPrefsChange(a, { kind: 'hide_toggle', field: 'c', automatic: true }).shown).toEqual([]);
  });
  it('show_all_automatic', () => {
    const p = { ...emptyPrefs(), hidden: ['n'], shown: ['c'] };
    expect(applyPrefsChange(p, { kind: 'show_all', automatic: ['c', 'u'] })).toMatchObject({ hidden: [], shown: ['c', 'u'] });
    expect(applyPrefsChange(p, { kind: 'show_all' })).toMatchObject({ hidden: [], shown: [] });
  });
});

describe('fieldForm', () => {
  it('targets_new_pairs', () => {
    expect(typeTargets(f('text'), false)).toEqual(expect.arrayContaining(['email', 'url', 'phone']));
    expect(typeTargets(f('created_by'), false)).toEqual([]);
    expect(typeTargets(f('number'), false)).toEqual(expect.arrayContaining(['percent', 'rating']));
  });
  const t = (key: string, v?: Record<string, string | number>) => {
    const path = key.split('.');
    let s: unknown = en.erp;
    for (const p of path) s = (s as Record<string, unknown>)[p];
    return String(s).replace(/\{(\w+)\}/g, (_, k) => String(v?.[k] ?? `{${k}}`));
  };
  it('error_text_field_and_max', () => {
    const low = { code: 'invalid', reason: 'next_number_low', max: 8150 } as const;
    expect(erpErrorText(t, low, [], 'en')).toContain('8,150');
    expect(erpErrorText(t, low, [], 'fa')).toContain('۸٬۱۵۰');
    const fields = [f('email', {}, { id: 'e', name_fa: 'ایمیل', name_en: 'Work email' })];
    expect(erpErrorText(t, { code: 'invalid', reason: 'bad_email', field_id: 'e' }, fields, 'en')).toContain('Work email');
    expect(erpErrorText(t, { code: 'invalid', reason: 'bad_email' })).toContain('This field');
    expect(cellErrorText(t, 'bad_rating', f('rating', { max: 8 }, { name_fa: 'امتیاز' }), 'fa')).toContain('8');
  });
});

describe('picker', () => {
  const label = (ty: FieldType) => (en.erp.types as Record<string, string>)[ty];
  const keys = (q: string) => filterTypes(q, label).flatMap((g) => g.types);
  it('filter_types_search_fa_en', () => {
    expect(keys('ایمیل')).toContain('email');
    expect(keys('mail')).toContain('email');
    expect(keys('زمان')).toEqual(expect.arrayContaining(['created_at', 'updated_at']));
    expect(keys('zzzz')).toEqual([]);
    expect(filterTypes('', label).length).toBe(6);
  });
  it('type_keywords_match_catalog', () => {
    for (const [ty, kw] of Object.entries(TYPE_KEYWORDS)) {
      expect(kw).toContain((en.erp.types as Record<string, string>)[ty]);
      expect(kw).toContain((fa.erp.types as Record<string, string>)[ty]);
    }
  });
});

describe('email mailto injection', () => {
  it('refuses characters that would add mailto: parameters', async () => {
    const { tidyText } = await import('@/lib/erp/cellInput');
    for (const v of ['a@b.com?cc=x@y.com', 'a,b@c.com', 'a%40@b.com', 'a@b.com#x', 'a&b@c.com', 'a=b@c.com']) {
      expect(tidyText('email', v)).toBeNull();
    }
    expect(tidyText('email', 'ali.rezaei+sales@pars-steel.co.ir')).toBe('ali.rezaei+sales@pars-steel.co.ir');
  });
});
