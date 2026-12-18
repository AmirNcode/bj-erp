'use client';

import { createContext, useCallback, useContext, useMemo, useState } from 'react';
import { saveUiPrefs } from '@/lib/actions/erp';
import type { ErpBootstrap, UiPrefs } from '@/lib/erp/types';
import { useViewAs } from '../../_components/ViewAsContext';

const ErpBootContext = createContext<ErpBootstrap | null>(null);
type UiCtx = { prefs: UiPrefs; set: (p: UiPrefs) => void };
const UiPrefsContext = createContext<UiCtx | null>(null);

export function ErpBootstrapProvider({ value, children }: { value: ErpBootstrap; children: React.ReactNode }) {
  return (
    <ErpBootContext.Provider value={value}>
      <UiPrefsProvider initial={value.ui ?? {}}>{children}</UiPrefsProvider>
    </ErpBootContext.Provider>
  );
}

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
