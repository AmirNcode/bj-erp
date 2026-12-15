'use client';

import { useId, useState } from 'react';
import { useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { Plus } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { saveCity } from '@/lib/actions/erp';
import { formatNumber } from '@/lib/erp/format';
import type { City, Places } from '@/lib/erp/types';
import { nativeSelectClass } from '@/lib/native-select';
import { PageHeader } from '../../_components/PageHeader';
import { useViewAs } from '../../_components/ViewAsContext';
import { CityDialog } from './CityDialog';
import { useErpBoot } from './ErpBootContext';

const tag = 'rounded-sm bg-secondary px-1.5 py-0.5 text-xs';
const muted = <span className="text-muted-foreground">—</span>;

/** Settings › Cities: the cities of one province, shared with old Sales. `tabs` = the tab bar. */
export function CitiesEditor({ tabs, places }: { tabs: React.ReactNode; places: Places }) {
  const t = useTranslations('erp');
  const locale = useLocale() === 'fa' ? 'fa' : 'en';
  const boot = useErpBoot();
  const viewAs = useViewAs();
  const router = useRouter();
  const selectId = useId();
  const canEdit = boot.caps.build && !viewAs;
  const provinces = [...places.provinces].sort((a, b) => a.name_fa.localeCompare(b.name_fa, 'fa'));
  const [province, setProvince] = useState(provinces[0]?.code ?? '');
  const [cities, setCities] = useState<City[]>(places.cities);
  const [dlg, setDlg] = useState<{ city: City | null } | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [alert, setAlert] = useState<string | null>(null);

  const list = cities.filter((c) => c.province_code === province).sort((a, b) => a.name_fa.localeCompare(b.name_fa, 'fa'));
  const nameOf = (c: City) => (locale === 'en' ? c.name_en || c.name_fa : c.name_fa);
  const upsert = (c: City) => {
    setCities((all) => (all.some((x) => x.id === c.id) ? all.map((x) => (x.id === c.id ? c : x)) : [...all, c]));
    router.refresh();
  };
  const toggle = async (c: City) => {
    setBusy(c.id);
    setAlert(null);
    // The save overwrites the names, so send both back with the new state.
    const r = await saveCity({ id: c.id, name_fa: c.name_fa, name_en: c.name_en, active: !c.active });
    setBusy(null);
    if (r.ok) upsert(r.data);
    else setAlert(t(r.code === 'forbidden' || r.code === 'not_found' || r.code === 'read_only' ? `errors.${r.code}` : 'errors.unknown'));
  };

  const add = (
    <Button onClick={() => setDlg({ city: null })} disabled={!province} className="max-md:h-11 max-md:w-full">
      <Plus aria-hidden="true" />
      {t('settings.addCity')}
    </Button>
  );
  const status = (c: City) => <span className={tag}>{t(c.active ? 'settings.active' : 'settings.cityHidden')}</span>;
  const hideShow = (c: City) => !canEdit ? null : (
    <Button
      variant="ghost"
      pending={busy === c.id}
      aria-label={t(c.active ? 'settings.hideCityFor' : 'settings.showCityFor', { name: nameOf(c) })}
      onClick={() => toggle(c)}
      className="max-md:h-11"
    >
      {t(c.active ? 'settings.hideCity' : 'settings.showCity')}
    </Button>
  );
  const nameButton = (c: City) => canEdit ? (
    <button type="button" aria-label={t('settings.editCityFor', { name: c.name_fa })} onClick={() => setDlg({ city: c })}
      className="text-start underline-offset-4 hover:underline max-md:min-h-11">
      {c.name_fa}
    </button>
  ) : <>{c.name_fa}</>;

  return (
    <div className="flex w-full flex-col gap-4">
      <PageHeader title={t('settings.title')} action={canEdit ? <div className="w-full sm:w-auto">{add}</div> : undefined} />
      {tabs}

      <div className="grid gap-1.5">
        <label htmlFor={selectId} className="text-sm font-medium">{t('settings.province')}</label>
        <select id={selectId} value={province} onChange={(e) => setProvince(e.target.value)} className={`${nativeSelectClass} sm:w-64`}>
          {provinces.map((p) => <option key={p.code} value={p.code}>{locale === 'en' ? p.name_en || p.name_fa : p.name_fa}</option>)}
        </select>
      </div>
      <p className="text-sm text-muted-foreground">{t('settings.cityCount', { n: formatNumber(list.length, 0, locale) })}</p>
      <p className="max-w-prose text-sm text-muted-foreground">{t('settings.citiesNote')}</p>
      {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}

      {list.length === 0 ? (
        <p className="max-w-prose py-6 text-sm text-muted-foreground">{t('settings.emptyCities')}</p>
      ) : (
        <>
          <div className="hidden overflow-x-auto border-b border-border md:block">
            <table className="data-table w-full">
              <thead>
                <tr>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colNameFa')}</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colNameEn')}</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colStatus')}</th>
                  <th scope="col" className="w-0 px-3 py-2.5"><span className="sr-only">{t('common.edit')}</span></th>
                </tr>
              </thead>
              <tbody className="divide-y divide-border">
                {list.map((c) => (
                  <tr key={c.id} className={c.active ? '' : 'text-muted-foreground'}>
                    <td className="whitespace-nowrap px-3 py-2">{nameButton(c)}</td>
                    <td className="whitespace-nowrap px-3 py-2" dir="ltr">{c.name_en || muted}</td>
                    <td className="whitespace-nowrap px-3 py-2">{status(c)}</td>
                    <td className="whitespace-nowrap px-3 py-2">{hideShow(c)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          <ul className="divide-y divide-border border-b border-border md:hidden">
            {list.map((c) => (
              <li key={c.id} className={`flex items-center gap-3 py-2 ${c.active ? '' : 'text-muted-foreground'}`}>
                <div className="min-w-0 flex-1">
                  <p className="font-medium">{nameButton(c)}</p>
                  {c.name_en && <p className="text-sm text-muted-foreground" dir="ltr">{c.name_en}</p>}
                </div>
                {status(c)}
                {hideShow(c)}
              </li>
            ))}
          </ul>
        </>
      )}

      <CityDialog
        key={dlg?.city?.id ?? 'new'}
        open={dlg !== null}
        onOpenChange={(o) => { if (!o) setDlg(null); }}
        city={dlg?.city ?? null}
        province={province}
        onSaved={upsert}
      />
    </div>
  );
}
