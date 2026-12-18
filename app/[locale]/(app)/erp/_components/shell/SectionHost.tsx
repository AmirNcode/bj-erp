'use client';

import { useRouter } from 'next/navigation';
import { useLocale } from 'next-intl';
import type { ErpTable } from '@/lib/erp/types';
import { AccessDialog } from '../build/AccessDialog';
import type { TableCtx } from '../grid/types';
import { sectionPath } from '@/lib/erp/sections';

/**
 * Interim host for the Access section: the table menu's lists, open over the
 * section (closing goes back to Data). Later phases of the redesign replace each with its own page.
 */
export function SectionHost({ table }: { table: ErpTable; kind: 'access' }) {
  const router = useRouter();
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  // The lists read only the table and the locale.
  const ctx = { table, locale } as unknown as TableCtx;
  const onOpenChange = (o: boolean) => { if (!o) router.push(`/${rawLocale}${sectionPath(table.id, 'data')}`); };
  return <AccessDialog open onOpenChange={onOpenChange} ctx={ctx} />;
}
