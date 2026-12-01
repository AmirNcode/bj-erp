/** ERP › Sales (FR-94): settings and the ledger import, for `sales_settings` holders. */

export const dynamic = 'force-dynamic';

import { notFound } from 'next/navigation';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { listSalesRecordNumbers } from '@/lib/actions/sales';
import { BUILTIN_RECORD_FIELDS } from '@/lib/sales/builtinFields';
import { FIELD_COLUMNS, type FieldIoLabels } from '@/lib/sales/fieldImport';
import type { FieldType } from '@/lib/sales/types';
import { loadSalesBootstrap } from '../_components/load';
import { SettingsView } from '../_components/SettingsView';

type Props = { params: Promise<{ locale: string }> };

export default async function SalesSettingsPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const boot = await loadSalesBootstrap();
  const { caps } = boot;
  if (!caps.settings && !caps.fields && !caps.fields_io) notFound();
  // The import preview says how many ledger rows already exist here.
  const list = caps.settings ? await listSalesRecordNumbers() : null;
  const numbers = list?.ok ? list.data : { app: [], ledger: [], inquiry: [] };
  // Export / import read both languages whatever the page language is.
  const types: FieldType[] = ['text', 'number', 'date', 'select', 'yes_no'];
  const [fa, en] = await Promise.all((['fa', 'en'] as const).map((l) => getTranslations({ locale: l, namespace: 'sales' })));
  const labels: FieldIoLabels = {
    builtin: Object.fromEntries(BUILTIN_RECORD_FIELDS.map((b) => [b.key, { fa: fa(`field.${b.key}`), en: en(`field.${b.key}`) }])),
    headers: {
      fa: Object.fromEntries(FIELD_COLUMNS.map((c) => [c, fa(`settings.fieldsIo.col.${c}`)])) as FieldIoLabels['headers']['fa'],
      en: Object.fromEntries(FIELD_COLUMNS.map((c) => [c, en(`settings.fieldsIo.col.${c}`)])) as FieldIoLabels['headers']['en'],
    },
    types: {
      fa: Object.fromEntries(types.map((ty) => [ty, fa(`fieldType.${ty}`)])) as FieldIoLabels['types']['fa'],
      en: Object.fromEntries(types.map((ty) => [ty, en(`fieldType.${ty}`)])) as FieldIoLabels['types']['en'],
    },
  };
  return <SettingsView boot={boot} numbers={numbers} labels={labels} />;
}
