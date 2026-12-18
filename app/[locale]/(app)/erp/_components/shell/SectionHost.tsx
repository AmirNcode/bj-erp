'use client';

import { useRouter } from 'next/navigation';
import { useLocale } from 'next-intl';
import type { ErpTable } from '@/lib/erp/types';
import { AccessDialog } from '../build/AccessDialog';
import { AutomationsList } from '../build/AutomationsList';
import { FormsList } from '../build/FormsList';
import type { TableCtx } from '../grid/types';
import { sectionPath } from '@/lib/erp/sections';

/**
 * Interim host for the Forms, Automations and Access sections: the table menu's lists, open over the
 * section (closing goes back to Data). Later phases of the redesign replace each with its own page.
 */
export function SectionHost({ table, kind }: { table: ErpTable; kind: 'forms' | 'automations' | 'access' }) {
  const router = useRouter();
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  // The lists read only the table and the locale.
  const ctx = { table, locale } as unknown as TableCtx;
  const onOpenChange = (o: boolean) => { if (!o) router.push(`/${rawLocale}${sectionPath(table.id, 'data')}`); };
  if (kind === 'access') return <AccessDialog open onOpenChange={onOpenChange} ctx={ctx} />;
  if (kind === 'automations') return <AutomationsList open onOpenChange={onOpenChange} ctx={ctx} />;
  return <FormsList open onOpenChange={onOpenChange} ctx={ctx} />;
}
