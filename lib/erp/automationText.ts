import { erpLabel } from './format';
import { isMoment } from './automationForm';
import type { Automation, ErpField, ErpTableSummary } from './types';

type Tr = (key: string, values?: Record<string, string | number>) => string;
type Loc = 'fa' | 'en';

const join = (xs: string[], locale: Loc) => xs.join(locale === 'fa' ? '، ' : ', ');
const optName = (o: { name_fa: string; name_en: string | null }, locale: Loc) => (locale === 'en' ? o.name_en || o.name_fa : o.name_fa);
const fieldName = (fields: ErpField[], id: string | null | undefined, locale: Loc) => {
  const f = fields.find((x) => x.id === id);
  return f ? erpLabel(f, locale) : '';
};

/** "When Status is Bid" / "When Due date changes" (t = the `erp` namespace). */
export function whenText(t: Tr, r: Automation, fields: ErpField[], locale: Loc): string {
  const f = fields.find((x) => x.id === r.trigger.field_id);
  const field = fieldName(fields, r.trigger.field_id, locale);
  if (isMoment(r.trigger.values)) return t(`auto.when_${r.trigger.values}`, { field });
  const values = typeof r.trigger.values === 'boolean'
    ? t(r.trigger.values ? 'common.yes' : 'common.no')
    : join((f?.config?.options ?? []).filter((o) => (r.trigger.values as string[]).includes(o.id)).map((o) => optName(o, locale)), locale);
  return t('auto.whenIs', { field, values });
}

/** The trigger alone, for a tile's sub-line: "Status is Bid" / "Due date changes". */
export function triggerText(t: Tr, r: Automation, fields: ErpField[], locale: Loc): string {
  const f = fields.find((x) => x.id === r.trigger.field_id);
  const field = fieldName(fields, r.trigger.field_id, locale);
  if (isMoment(r.trigger.values)) return t(`ui.trigger_${r.trigger.values}`, { field });
  const values = typeof r.trigger.values === 'boolean'
    ? t(r.trigger.values ? 'common.yes' : 'common.no')
    : join((f?.config?.options ?? []).filter((o) => (r.trigger.values as string[]).includes(o.id)).map((o) => optName(o, locale)), locale);
  return t('ui.triggerIs', { field, values });
}

/** Full sentence of what the rule does. */
export function doesText(t: Tr, r: Automation, fields: ErpField[], tables: ErpTableSummary[], locale: Loc): string {
  if (r.kind === 'fill') return t('auto.doesFill', { fields: join(r.action.fills.map((x) => fieldName(fields, x.field_id, locale)), locale) });
  const target = tables.find((x) => x.id === r.action.target_table_id);
  const table = target ? erpLabel(target, locale) : '';
  if (r.kind === 'update') return t('auto.doesUpdate', { table });
  return r.action.names_field_id
    ? t('auto.doesCreateNames', { table, field: fieldName(fields, r.action.names_field_id, locale) })
    : t('auto.doesCreate', { table });
}

/** Short kind tag: "Create rows → Sales" / "Fill in fields" / "Update linked → Sales". */
export function kindTag(t: Tr, r: Automation, tables: ErpTableSummary[], locale: Loc): string {
  if (r.kind === 'fill') return t('ui.kindFill');
  const target = tables.find((x) => x.id === r.action.target_table_id);
  const table = target ? erpLabel(target, locale) : '';
  return t(r.kind === 'update' ? 'ui.kindUpdate' : 'ui.kindCreate', { table });
}
