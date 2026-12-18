import type { useTranslations } from 'next-intl';
import { isMoment } from '@/lib/erp/automationForm';
import { erpLabel } from '@/lib/erp/format';
import type { Automation, AutomationInput, ErpField, ErpTableSummary } from '@/lib/erp/types';

type T = ReturnType<typeof useTranslations<'erp'>>;
type Rule = Pick<Automation | AutomationInput, 'kind' | 'trigger' | 'action'>;

const sep = (locale: string) => (locale === 'fa' ? '، ' : ', ');
const fieldName = (fields: ErpField[], id: string | null | undefined, locale: string) => {
  const f = fields.find((x) => x.id === id);
  return f ? erpLabel(f, locale) : '';
};

/** "When Status is Bid" / "When Deadline changes": a rule's trigger in words (list, phone card, plain-words panel). */
export function ruleWhen(t: T, r: Rule, fields: ErpField[], locale: string): string {
  const f = fields.find((x) => x.id === r.trigger.field_id);
  const field = fieldName(fields, r.trigger.field_id, locale);
  if (isMoment(r.trigger.values)) return t(`auto.when_${r.trigger.values}`, { field });
  const optName = (o: { name_fa: string; name_en: string | null }) => (locale === 'en' ? o.name_en || o.name_fa : o.name_fa);
  const values = typeof r.trigger.values === 'boolean'
    ? t(r.trigger.values ? 'common.yes' : 'common.no')
    : (f?.config?.options ?? []).filter((o) => (r.trigger.values as string[]).includes(o.id)).map(optName).join(sep(locale));
  return t('auto.whenIs', { field, values });
}

/** "Creates one row in Sales …": what a rule does, in words. */
export function ruleDoes(t: T, r: Rule, fields: ErpField[], tables: ErpTableSummary[], locale: string): string {
  if (r.kind === 'fill') return t('auto.doesFill', { fields: r.action.fills.map((x) => fieldName(fields, x.field_id, locale)).join(sep(locale)) });
  const target = tables.find((x) => x.id === r.action.target_table_id);
  const table = target ? erpLabel(target, locale) : '';
  if (r.kind === 'update') return t('auto.doesUpdate', { table });
  return r.action.names_field_id
    ? t('auto.doesCreateNames', { table, field: fieldName(fields, r.action.names_field_id, locale) })
    : t('auto.doesCreate', { table });
}
