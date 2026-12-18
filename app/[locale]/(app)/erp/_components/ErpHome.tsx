'use client';

import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { LinkPending } from '@/components/LinkPending';
import type { WorkList } from '@/lib/erp/types';
import { useViewAs } from '../../_components/ViewAsContext';
import { useErpBoot } from './ErpBootContext';
import { AdminHome } from './home/AdminHome';
import { StaffHome } from './home/StaffHome';

/** ERP home (docs/ERP-UI.md §4): the admin builds (modules, tables, forms, automations); everyone else works records. */
export function ErpHome({ hasSales, work = null }: { hasSales: boolean; work?: WorkList | null }) {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const boot = useErpBoot();
  const viewAs = useViewAs();
  const build = boot.caps.build && !viewAs;
  const nothing = !build && boot.tables.length === 0;
  return (
    <div className="flex w-full flex-col gap-4">
      {nothing ? (
        <div className="max-w-prose py-6">
          <h1 className="text-xl font-bold max-md:sr-only">{t('title')}</h1>
          <h2 className="mt-4 text-base font-semibold">{t('home.emptyOtherTitle')}</h2>
          <p className="mt-1 text-sm text-muted-foreground">{t('home.emptyOtherBody')}</p>
        </div>
      ) : build ? <AdminHome /> : <StaffHome initial={work} />}
      {hasSales && (
        <p className="text-sm">
          <Link href={`/${rawLocale}/sales`} className="relative inline-flex items-center gap-1 rounded-sm text-primary underline-offset-4 outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50">
            {t('home.salesCurrent')}
            <LinkPending />
          </Link>
        </p>
      )}
    </div>
  );
}
