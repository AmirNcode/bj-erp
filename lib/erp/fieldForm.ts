// Pure rules of the field builder (spec §7.4, D13). No Next.js imports.
import { formulaErrorText } from '@/lib/erp/formulaErrors';
import { erpLabel, formatNumber } from '@/lib/erp/format';
import type { ErpField, ErpReason, FieldInput, FieldType, Named } from '@/lib/erp/types';

/** Twin of SQL `private.erp_name_key`: ي/ك → ی/ک, no ZWNJ, trimmed, one space, lower case. */
export function erpNameKey(s: string): string {
  return s
    .replace(/ي/g, 'ی')
    .replace(/ك/g, 'ک')
    .replace(/‌/g, '')
    .trim()
    .replace(/\s+/g, ' ')
    .toLowerCase();
}

type Errors = Partial<Record<'name_fa' | 'name_en' | 'config', ErpReason>>;

export function validateFieldForm(input: FieldInput, fields: ErpField[]): Errors {
  const out: Errors = {};
  const fa = (input.name_fa ?? '').trim();
  const en = (input.name_en ?? '').trim();
  if (fa.length > 80) out.name_fa = 'too_long';
  if (!en) out.name_en = 'name_required';
  else if (en.length > 80) out.name_en = 'too_long';

  const taken = new Set<string>();
  for (const f of fields) {
    if (!f.active || f.id === input.id) continue;
    if (f.name_fa) taken.add(erpNameKey(f.name_fa));
    taken.add(erpNameKey(f.name_en));
  }
  if (!out.name_fa && fa && taken.has(erpNameKey(fa))) out.name_fa = 'name_taken';
  if (!out.name_en && en && taken.has(erpNameKey(en))) out.name_en = 'name_taken';

  if (input.type === 'money') {
    const id = input.config?.currency_field_id;
    if (!id || !fields.some((f) => f.id === id && f.active && f.type === 'currency')) out.config = 'bad_value';
  }
  // An existing link keeps its target (the edit sends only `multiple`); only a new link must name one.
  if (input.type === 'link' && !input.id && !input.config?.target_table_id) out.config = 'link_target';
  if (input.type === 'lookup' && (!input.config?.link_field_id || !input.config?.target_field_id)) out.config = 'bad_value';
  if (input.type === 'rollup') {
    const c = input.config ?? {};
    const d = c.decimals;
    if (
      !c.link_field_id || !c.fn || (c.fn !== 'count' && !c.target_field_id)
      || (d !== undefined && (!Number.isInteger(d) || d < 0 || d > 4))
    ) out.config = 'bad_value';
  }
  if (input.type === 'formula' && !input.config?.ast) out.config = 'bad_formula';
  if (input.type === 'city') {
    const pid = input.config?.province_field_id;
    if (!pid || !fields.some((f) => f.id === pid && f.active && f.type === 'province')) out.config = 'bad_value';
  }
  if (input.type === 'single_select' || input.type === 'multi_select' || input.type === 'checkbox') {
    const def = input.config?.default;
    const ids = Array.isArray(def) ? def : typeof def === 'string' && def !== '' ? [def] : [];
    if (input.type !== 'checkbox' && ids.length) {
      const known = new Set((input.config?.options ?? []).filter((o) => o.active).map((o) => o.id));
      if (ids.some((x) => !known.has(x))) out.config = 'bad_option';
    }
  }
  if (input.type === 'single_select' || input.type === 'multi_select') {
    const options = input.config?.options ?? [];
    if (options.length > 500) out.config = 'too_many_options';
    else {
      const seen = new Set<string>();
      for (const o of options) {
        const k = erpNameKey(o.name_fa);
        if (!k || seen.has(k)) { out.config = 'bad_option'; break; }
        seen.add(k);
      }
    }
  }
  return out;
}

const TARGETS: Partial<Record<FieldType, FieldType[]>> = {
  text: ['long_text', 'number', 'date', 'single_select', 'email', 'url', 'phone'],
  long_text: ['text'],
  number: ['text', 'money', 'percent', 'rating'],
  money: ['text', 'number'],
  email: ['text'],
  url: ['text'],
  phone: ['text'],
  province: ['text'],
  city: ['text'],
  percent: ['text', 'number'],
  duration: ['text'],
  rating: ['text'],
  date: ['text'],
  single_select: ['text', 'multi_select'],
  multi_select: ['text', 'single_select'],
  checkbox: ['text'],
  person: ['text'],
};

export function typeTargets(f: ErpField, isPrimary: boolean): FieldType[] {
  const all = TARGETS[f.type] ?? [];
  return isPrimary ? all.filter((t) => t === 'text' || t === 'number' || t === 'date') : all;
}

type T = (key: string, values?: Record<string, string | number>) => string;

type ErrorLike = { code: string; reason?: string; count?: number; names?: string[]; clash_field_id?: string; clash_name_fa?: string;
  clash_name_en?: string; field_id?: string; max?: number; cause?: ErrorLike; cause_field?: Named };

type TakenError = { reason?: string; names?: string[]; clash_field_id?: string; clash_name_fa?: string; clash_name_en?: string };

/** The named single-link refusal: both rows and the field that holds the link; null when the error lacks the names. */
export function linkTakenText(t: T, e: TakenError, locale: string): string | null {
  if (e.reason !== 'link_single' || !e.names || e.names.length < 2 || !e.clash_name_fa) return null;
  return t('errors.link_taken', {
    row: e.names[0], holder: e.names[1], field: locale === 'en' ? e.clash_name_en || e.clash_name_fa : e.clash_name_fa,
  });
}

const WORK_TAG = ' › #work';

/** The ` › #work` tag SQL puts on a table's assigned-work settings reads as the words in the reader's language. */
const readableName = (t: T, n: string): string =>
  n.endsWith(WORK_TAG) ? `${n.slice(0, -WORK_TAG.length)} › ${t('work.settings')}` : n;

/** User-facing text of a failed action (`t` = `useTranslations('erp')`). */
export function erpErrorText(
  t: T, e: ErrorLike, fields?: ErpField[], locale: string = 'fa',
): string {
  const taken = linkTakenText(t, e, locale);
  if (taken) return taken;
  if (e.reason === 'bad_formula') {
    const names = e.names ?? [];
    return formulaErrorText(t, { code: names[0] ?? '', args: names.slice(1) }, fields ?? [], locale);
  }
  if (e.reason === 'automation') {
    const cause = e.cause
      ? erpErrorText(t, { ...e.cause, ...(e.cause_field ? { field_id: CAUSE_FIELD } : {}) },
        e.cause_field ? [causeField(e.cause_field), ...(fields ?? [])] : fields, locale)
      : t('errors.unknown');
    return t('errors.automation', { rule: e.names?.[0] ?? '', cause });
  }
  if (e.reason && e.reason !== 'cell' && e.reason !== 'schema') {
    const field = fields?.find((f) => f.id === e.field_id);
    const max = e.max ?? field?.config?.max ?? 5;
    return t(`errors.${e.reason}`, {
      names: (e.names ?? []).map((n) => readableName(t, n)).join('، '), count: e.count ?? 0,
      max: e.reason === 'next_number_low' ? formatNumber(max, 0, locale === 'fa' ? 'fa' : 'en') : max,
      field: field ? erpLabel(field, locale) : t('common.thisField'),
    });
  }
  if (e.code === 'forbidden' || e.code === 'not_found' || e.code === 'read_only') return t(`errors.${e.code}`);
  return t('errors.unknown');
}

const CAUSE_FIELD = '__cause_field';
const causeField = (n: Named): ErpField => ({
  id: CAUSE_FIELD, table_id: '', type: 'text', name_fa: n.name_fa, name_en: n.name_en, config: {}, position: 0, active: true,
});

/** Text of a client-side parse error for one field (same values as `erpErrorText`). */
export function cellErrorText(t: T, reason: ErpReason, field: ErpField, locale: 'fa' | 'en'): string {
  return t(`errors.${reason}`, {
    names: '', count: 0, max: field.config?.max ?? 5,
    field: erpLabel(field, locale),
  });
}
