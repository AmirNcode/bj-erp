/**
 * Home: the ERP tile (FR-105 §6.4) for everyone with ERP access: "3 new items · 1 due soon", or "No new items".
 * A server component on purpose: the `erp` messages never reach the browser on Home (the root layout strips them).
 * Renders nothing without ERP access, or when the call is refused (test accounts).
 */

import Link from 'next/link';
import { getTranslations } from 'next-intl/server';
import { getCachedPermissions } from '@/lib/auth/context';
import { can } from '@/lib/permissions/catalog';
import { erpWork } from '@/lib/actions/erp';
import { workSummary } from '@/lib/erp/work';

export async function ErpWorkCard({ locale, userId }: { locale: string; userId: string }) {
  if (!can(await getCachedPermissions(userId), 'erp', 'read')) return null;
  const r = await erpWork(0, 1);
  if (!r.ok) return null;
  const t = await getTranslations('erp');
  const attention = r.data.totals.new + r.data.totals.due_soon + r.data.totals.overdue > 0;

  return (
    <Link
      href={`/${locale}/erp`}
      className={`relative mb-5 flex items-center justify-between gap-3 rounded-xl border p-4 transition-colors max-md:min-h-11 ${
        attention
          ? 'border-warning/30 bg-warning-foreground text-warning hover:border-warning/50'
          : 'border-border bg-card text-foreground hover:bg-accent'
      }`}
      data-testid="home-erp-work"
    >
      <span className="flex flex-col gap-0.5">
        <span className="text-xs font-medium opacity-80">{t('work.tileTitle')}</span>
        <span className="text-sm font-semibold">
          {workSummary((k, v) => t(k as never, v as never), r.data.totals, locale === 'fa' ? 'fa' : 'en')}
        </span>
      </span>
      <span className="text-xs font-medium">›</span>
    </Link>
  );
}
