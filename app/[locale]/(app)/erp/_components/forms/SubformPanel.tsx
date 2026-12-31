'use client';

import { useMemo } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { erpLabel } from '@/lib/erp/format';
import { DRAFT_ERROR, type NewRowDraft } from '@/lib/erp/subforms';
import type { CellValue, ErpForm, ErpReason, Person } from '@/lib/erp/types';
import { FormFields } from './FormFields';

/** The inline sub-form of one new row of a link field (a child create form, no nesting). */
export function SubformPanel({ sub, draft, canAssign, people, onPeople, errors, onChange, onDone, onRemove }: {
  sub: ErpForm; draft: NewRowDraft; canAssign: boolean;
  people: Record<string, Person>; onPeople: (p: Record<string, Person>) => void;
  errors: Record<string, string>;
  onChange: (fieldId: string, value: CellValue | null, parseError: ErpReason | null) => void;
  onDone: () => void; onRemove: () => void;
}) {
  const t = useTranslations('erp');
  const locale = useLocale() === 'en' ? 'en' : 'fa';
  const flat = useMemo<ErpForm>(() => ({ ...sub, subforms: undefined }), [sub]);
  return (
    <div className="grid w-full gap-4 rounded-md border border-border p-3" role="group" aria-label={erpLabel(sub, locale)}>
      <h3 className="text-sm font-semibold">{erpLabel(sub, locale)}</h3>
      <FormFields
        form={flat} values={draft.values} onChange={onChange} errors={errors}
        canAssign={canAssign} people={people} onPeople={onPeople} rateBox={false}
      />
      {errors[DRAFT_ERROR] && <p role="alert" className="text-sm text-destructive">{errors[DRAFT_ERROR]}</p>}
      <div className="flex flex-col gap-2 sm:flex-row">
        <Button type="button" onClick={onDone} className="max-md:h-11">{t('forms.newDone')}</Button>
        <Button type="button" variant="outline" onClick={onRemove} className="max-md:h-11">{t('forms.newRemove')}</Button>
      </div>
    </div>
  );
}
