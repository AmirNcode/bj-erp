/** ERP settings (FR-102): currencies and modules, for builders (`erp` build capability). */

export const dynamic = 'force-dynamic';

import { notFound } from 'next/navigation';
import { setRequestLocale } from 'next-intl/server';
import { erpPlaces } from '@/lib/actions/erp';
import { CitiesEditor } from '../_components/CitiesEditor';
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
  const q = (await searchParams).tab;
  const tab = q === 'modules' ? 'modules' : q === 'cities' ? 'cities' : 'currencies';
  const tabs = <ErpSettingsTabs tab={tab} />;
  if (tab === 'cities') {
    const places = await erpPlaces();
    if (!places.ok) notFound();
    return <CitiesEditor tabs={tabs} places={places.data} />;
  }
  return tab === 'modules' ? <ModulesEditor tabs={tabs} /> : <CurrenciesEditor tabs={tabs} />;
}
