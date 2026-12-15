'use client';

import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { LinkPending } from '@/components/LinkPending';
import { tabClass, tabListClass } from '@/lib/ui/tabs';

export type ErpSettingsTab = 'currencies' | 'cities' | 'modules';

export function ErpSettingsTabs({ tab }: { tab: ErpSettingsTab }) {
  const t = useTranslations('erp.settings');
  const locale = useLocale();
  const items: { key: ErpSettingsTab; label: string }[] = [
    { key: 'currencies', label: t('tabCurrencies') },
    { key: 'cities', label: t('tabCities') },
    { key: 'modules', label: t('tabModules') },
  ];
  return (
    <nav aria-label={t('title')} className={tabListClass}>
      {items.map((i) => (
        <Link
          key={i.key}
          href={`/${locale}/erp/settings?tab=${i.key}`}
          scroll={false}
          aria-current={tab === i.key ? 'page' : undefined}
          className={tabClass(tab === i.key)}
        >
          {i.label}
          <LinkPending />
        </Link>
      ))}
    </nav>
  );
}
