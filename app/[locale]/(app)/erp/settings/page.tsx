/** ERP settings (FR-102): currencies and modules, for builders (`erp` build capability). */

export const dynamic = 'force-dynamic';

import { notFound } from 'next/navigation';
import { setRequestLocale } from 'next-intl/server';
import { loadErpBootstrap } from '../_components/load';
import { CurrenciesEditor } from '../_components/CurrenciesEditor';
import { ErpSettingsTabs } from '../_components/ErpSettingsTabs';
import { ModulesEditor } from '../_components/ModulesEditor';

type Props = { params: Promise<{ locale: string }>; searchParams: Promise<{ tab?: string }> };

export default async function ErpSettingsPage({ params, searchParams }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const boot = await loadErpBootstrap();
  if (!boot || !boot.caps.build) notFound();
  const tab = (await searchParams).tab === 'modules' ? 'modules' : 'currencies';
  const tabs = <ErpSettingsTabs tab={tab} />;
  return tab === 'modules' ? <ModulesEditor tabs={tabs} /> : <CurrenciesEditor tabs={tabs} />;
}
