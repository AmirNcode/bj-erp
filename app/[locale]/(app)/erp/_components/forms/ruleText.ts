'use client';

import { useTranslations } from 'next-intl';
import { erpLabel } from '@/lib/erp/format';
import { itemLabel, workingRule } from '@/lib/erp/forms';
import type { ErpForm, FormItem } from '@/lib/erp/types';

/** "When Bond is ticked": what makes a form item show; null without a rule. A broken rule says so. */
export function useRuleText(form: Pick<ErpForm, 'items' | 'fields'>, locale: 'fa' | 'en'): (it: FormItem) => string | null {
  const t = useTranslations('erp.formsUi');
  return (it) => {
    if (it.t !== 'field' || !it.show_when) return null;
    const rule = workingRule(form, it);
    const c = form.fields.find((f) => f.id === rule?.field_id);
    if (!rule || !c) return t('tagBroken');
    const on = form.items.find((x) => x.t === 'field' && x.field_id === c.id);
    const field = on?.t === 'field' ? itemLabel(on, c, locale) : erpLabel(c, locale);
    if (rule.values === true) return t('tagTicked', { field });
    const chosen = rule.values;
    const options = (c.config.options ?? []).filter((o) => chosen.includes(o.id)).map((o) => (locale === 'en' && o.name_en) || o.name_fa);
    return t('tagList', { field, options: new Intl.ListFormat(locale, { type: 'disjunction' }).format(options) });
  };
}
