// Pure rules of the field builder (spec §7.4, D13). No Next.js imports.
import { formulaErrorText } from '@/lib/erp/formulaErrors';
import type { ErpField, ErpReason, FieldInput, FieldType } from '@/lib/erp/types';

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
  const fa = input.name_fa.trim();
  const en = (input.name_en ?? '').trim();
  if (!fa) out.name_fa = 'name_required';
  else if (fa.length > 80) out.name_fa = 'too_long';
  if (en.length > 80) out.name_en = 'too_long';

  const taken = new Set<string>();
  for (const f of fields) {
    if (!f.active || f.id === input.id) continue;
    taken.add(erpNameKey(f.name_fa));
    if (f.name_en) taken.add(erpNameKey(f.name_en));
  }
  if (!out.name_fa && taken.has(erpNameKey(fa))) out.name_fa = 'name_taken';
  if (!out.name_en && en && taken.has(erpNameKey(en))) out.name_en = 'name_taken';

  if (input.type === 'money') {
    const id = input.config?.currency_field_id;
    if (!id || !fields.some((f) => f.id === id && f.active && f.type === 'currency')) out.config = 'bad_value';
  }
  if (input.type === 'link' && !input.config?.target_table_id) out.config = 'link_target';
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
  text: ['long_text', 'number', 'date', 'single_select'],
  long_text: ['text'],
  number: ['text', 'money'],
  money: ['text', 'number'],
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

/** User-facing text of a failed action (`t` = `useTranslations('erp')`). */
export function erpErrorText(
  t: T, e: { code: string; reason?: string; count?: number; names?: string[] }, fields?: ErpField[], locale: string = 'fa',
): string {
  if (e.reason === 'bad_formula') {
    const names = e.names ?? [];
    return formulaErrorText(t, { code: names[0] ?? '', args: names.slice(1) }, fields ?? [], locale);
  }
  if (e.reason && e.reason !== 'cell' && e.reason !== 'schema') {
    return t(`errors.${e.reason}`, { names: (e.names ?? []).join('، '), count: e.count ?? 0 });
  }
  if (e.code === 'forbidden' || e.code === 'not_found' || e.code === 'read_only') return t(`errors.${e.code}`);
  return t('errors.unknown');
}
