'use client';

import { createContext, useContext } from 'react';
import type { ErpBootstrap } from '@/lib/erp/types';

const ErpBootContext = createContext<ErpBootstrap | null>(null);

export function ErpBootstrapProvider({ value, children }: { value: ErpBootstrap; children: React.ReactNode }) {
  return <ErpBootContext.Provider value={value}>{children}</ErpBootContext.Provider>;
}

export function useErpBoot(): ErpBootstrap {
  const v = useContext(ErpBootContext);
  if (!v) throw new Error('useErpBoot outside ErpBootstrapProvider');
  return v;
}
