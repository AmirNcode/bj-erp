'use client';

import { useEffect, useMemo, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { erpLabel } from '@/lib/erp/format';
import { createCells, defaultValues, isInputItem, type FormValues } from '@/lib/erp/forms';
import type { CellValue, ErpForm, ErpReason, ErpTable, Person } from '@/lib/erp/types';
import { useRefreshRates } from '../ErpBootContext';
import { FormFields } from '../forms/FormFields';
import { SidePanel } from '../ui/SidePanel';

/** Fields the panel cannot take before the row exists: links (and their sub-forms) and name lists. */
const LATER: ErpTable['fields'][number]['type'][] = ['link', 'names'];

/** The table as a create form: every typeable field in table order (no required marks; fields have none). */
function tableForm(table: ErpTable): ErpForm {
  const fields = table.fields.filter((f) => f.active).sort((a, b) => a.position - b.position);
  return {
    id: `table:${table.id}`, table_id: table.id, kind: 'create', name_fa: table.name_fa, name_en: table.name_en, position: 0, active: true,
    intro_fa: null, intro_en: null, version: 0, created_at: '', created_by: null, updated_at: '', updated_by: null,
    items: fields.filter((f) => isInputItem(f, true) && !LATER.includes(f.type)).map((f) => ({ t: 'field' as const, field_id: f.id, required: false })),
    table: { id: table.id, name_fa: table.name_fa, name_en: table.name_en, schema_version: table.schema_version, access: table.access, primary_field_id: table.primary_field_id },
    fields: table.fields, linked: table.linked,
  };
}

/**
 * "+ New record" (docs/ERP-UI.md §5): the table's fields in a side panel; Create makes the row in one
 * write, through the same path as Add record (automation confirm, created-rows toast).
 */
export function NewRecordPanel({ open, onOpenChange, table, locale, people, onPeople, onCreate }: {
  open: boolean; onOpenChange: (o: boolean) => void; table: ErpTable; locale: 'fa' | 'en';
  people: Record<string, Person>; onPeople: (p: Record<string, Person>) => void;
  onCreate: (cells: Record<string, CellValue | null>) => Promise<boolean>;
}) {
  const t = useTranslations('erp');
  const form = useMemo(() => tableForm(table), [table]);
  const [values, setValues] = useState<FormValues>(() => defaultValues(form, true));
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [pending, setPending] = useState(false);
  const refreshRates = useRefreshRates();
  const hasRates = table.fields.some((f) => f.active && f.type === 'currency');
  useEffect(() => { if (open && hasRates) void refreshRates(); }, [open, hasRates, refreshRates]);
  const later = table.fields.some((f) => f.active && LATER.includes(f.type));

  const onChange = (id: string, v: CellValue | null, reason: ErpReason | null) => {
    setValues((x) => ({ ...x, [id]: v }));
    setErrors((e) => {
      const next = { ...e };
      if (reason) next[id] = t(`errors.${reason}`);
      else delete next[id];
      return next;
    });
  };

  const submit = async () => {
    if (Object.keys(errors).length > 0) return;
    setPending(true);
    // No link items here, so no link deltas.
    const ok = await onCreate(createCells(form, values, true) as Record<string, CellValue | null>);
    setPending(false);
    if (ok) onOpenChange(false);
  };

  return (
    <SidePanel
      open={open}
      onOpenChange={onOpenChange}
      context={erpLabel(table, locale)}
      title={t('newRecord.title')}
      footer={
        <>
          <Button type="button" variant="outline" onClick={() => onOpenChange(false)} className="max-md:h-11">{t('newRecord.cancel')}</Button>
          <Button type="button" pending={pending} disabled={form.items.length === 0} onClick={() => void submit()} className="ms-auto max-md:h-11">
            {t('newRecord.create')}
          </Button>
        </>
      }
    >
      <div className="grid gap-5">
        <p className="text-sm text-muted-foreground">{t('newRecord.intro')}</p>
        {form.items.length === 0 ? (
          <p className="text-sm text-muted-foreground">{t('newRecord.noInputs')}</p>
        ) : (
          <FormFields form={form} values={values} onChange={onChange} errors={errors} canAssign people={people} onPeople={onPeople} />
        )}
        {later && <p className="text-xs text-muted-foreground">{t('newRecord.linksLater')}</p>}
      </div>
    </SidePanel>
  );
}
