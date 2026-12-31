'use client';

import { createContext, useCallback, useContext, useMemo, useRef, useState } from 'react';
import { erpRates, saveUiPrefs } from '@/lib/actions/erp';
import type { ErpBootstrap, RateMap, UiPrefs } from '@/lib/erp/types';
import { useViewAs } from '../../_components/ViewAsContext';

const ErpBootContext = createContext<ErpBootstrap | null>(null);
const RefreshRatesContext = createContext<() => Promise<RateMap | null>>(async () => null);
type UiCtx = { prefs: UiPrefs; set: (p: UiPrefs) => void };
const UiPrefsContext = createContext<UiCtx | null>(null);

export function ErpBootstrapProvider({ value, children }: { value: ErpBootstrap; children: React.ReactNode }) {
  // Rates loaded since the page was opened; the next server load brings its own.
  const [fresh, setFresh] = useState<{ of: ErpBootstrap; rates: RateMap } | null>(null);
  const boot = useMemo<ErpBootstrap>(() => (fresh?.of !== value ? value : {
    ...value,
    currencies: value.currencies.map((c) => (c.id in fresh.rates ? { ...c, general_rate: fresh.rates[c.id] } : c)),
  }), [value, fresh]);
  const calls = useRef(0);
  const refresh = useCallback(async () => {
    const call = ++calls.current;
    const r = await erpRates().catch(() => null);
    if (!r?.ok) return null;
    // An answer overtaken by a later call must not put older rates back.
    if (call === calls.current) setFresh({ of: value, rates: r.data });
    return r.data;
  }, [value]);
  return (
    <ErpBootContext.Provider value={boot}>
      <RefreshRatesContext.Provider value={refresh}>
        <UiPrefsProvider initial={value.ui ?? {}}>{children}</UiPrefsProvider>
      </RefreshRatesContext.Provider>
    </ErpBootContext.Provider>
  );
}

/** Loads today's rates into `useErpBoot().currencies` and returns them; null when they could not be loaded. */
export const useRefreshRates = (): (() => Promise<RateMap | null>) => useContext(RefreshRatesContext);

export function useErpBoot(): ErpBootstrap {
  const v = useContext(ErpBootContext);
  if (!v) throw new Error('useErpBoot outside ErpBootstrapProvider');
  return v;
}

/**
 * Remembered screen choices per person (tiles / list, open phone sections), stored in erp_ui_prefs.
 * Applied at once; saved in the background. Under View as nothing is saved (the session is read-only).
 */
function UiPrefsProvider({ initial, children }: { initial: UiPrefs; children: React.ReactNode }) {
  const viewAs = useViewAs();
  const [prefs, setPrefs] = useState<UiPrefs>(initial);
  const set = useCallback((p: UiPrefs) => {
    setPrefs((old) => ({ ...old, ...p, sections: { ...old.sections, ...p.sections } }));
    if (!viewAs) void saveUiPrefs(p);
  }, [viewAs]);
  const v = useMemo(() => ({ prefs, set }), [prefs, set]);
  return <UiPrefsContext.Provider value={v}>{children}</UiPrefsContext.Provider>;
}

export function useUiPrefs(): UiCtx {
  const v = useContext(UiPrefsContext);
  // Outside the ERP layout (previews, tests): local state only.
  const [local, setLocal] = useState<UiPrefs>({});
  return v ?? { prefs: local, set: (p) => setLocal((o) => ({ ...o, ...p, sections: { ...o.sections, ...p.sections } })) };
}
