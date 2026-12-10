import { emptyPrefs } from '@/lib/erp/query';
import type { RowDetail } from '@/lib/erp/types';
import type { TableCtx } from '../grid/types';

/**
 * The context a panel entry renders with. A row of the grid's own table uses the grid's context;
 * a row of another table gets a stand-in built from its detail (no grid rows, no building).
 */
export function linkedCtx(
  base: TableCtx, d: RowDetail, viewAs: boolean, h: { onSaved: () => void; reload: () => Promise<void> },
): TableCtx {
  if (d.table.id === base.table.id) return base;
  return {
    ...base,
    table: {
      ...d.table, position: 0, access: d.can_edit ? 'edit' : 'view', prefs: emptyPrefs(), build: false, linked: d.linked,
    },
    rows: [],
    setRows: () => h.onSaved(),
    refetch: h.onSaved,
    reloadTable: h.reload,
    canEdit: d.can_edit && !viewAs,
    canBuild: false,
    selected: null,
    setSelected: () => {},
    hideField: () => {},
  };
}
