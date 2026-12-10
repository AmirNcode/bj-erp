/**
 * FR-102: per-request loader for the ERP pages. `cache()` lets the layout and the page share one
 * bootstrap call. Server-only.
 */

import { cache } from 'react';
import { erpBootstrap } from '@/lib/actions/erp';

/** The caller's caps, modules, tables and currencies; null when the caller has no ERP access. */
export const loadErpBootstrap = cache(async () => {
  const r = await erpBootstrap();
  return r.ok ? r.data : null;
});
