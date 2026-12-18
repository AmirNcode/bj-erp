import { createContext } from 'react';
import type { ErpCurrency, ErpField, ErpRow, ErpTable, LinkedTable, Person, Places } from '@/lib/erp/types';

/** The table's `linked` defs for toolbar panels (GridToolbar does not pass them down). */
export const LinkedTablesContext = createContext<Record<string, LinkedTable>>({});

export type CellPos = { rowId: string; fieldId: string };

export type TableCtx = {
  table: ErpTable;
  reloadTable: () => Promise<void>; // refetch erpTable + rows
  rows: ErpRow[];
  setRows: (fn: (rows: ErpRow[]) => ErpRow[]) => void;
  refetch: () => void;
  people: Record<string, Person>;
  addPeople: (p: Record<string, Person>) => void;
  currencies: ErpCurrency[];
  places: Places | null;
  locale: 'fa' | 'en';
  selected: CellPos | null;
  setSelected: (p: CellPos | null) => void;
  canEdit: boolean; // table.access === 'edit' && !useViewAs()
  canBuild: boolean; // table.build && !useViewAs()
  hideField: (fieldId: string) => void;
};

export type GridExtensions = {
  editing?: CellPos | null;
  startEdit?: (p: CellPos) => void; // Enter / F2 / double-click on a cell
  renderEditor?: (row: ErpRow, field: ErpField) => React.ReactNode; // shown in the cell while editing === its pos
  renderCellNote?: (row: ErpRow, field: ErpField) => React.ReactNode; // under the value (pending / error / conflict)
  onCellKey?: (e: React.KeyboardEvent, row: ErpRow, field: ErpField) => boolean; // true = handled
  rowSelection?: { selected: ReadonlySet<string>; onChange: (next: Set<string>) => void };
  onOpenRow?: (rowId: string) => void;
  onOpenLinked?: (rowId: string, tableId: string) => void; // a link chip: open that row (row panel stack)
  headerMenu?: (field: ErpField) => React.ReactNode; // builders: the column's `…` menu
  editColumn?: (field: ErpField) => void; // builders: double-click on a header
  moveColumn?: (fieldId: string, to: number) => Promise<void> | void; // builders: `to` as app_erp_move_field's p_to
  orderColumns?: (ids: string[]) => Promise<string | null>; // builders: the Fields menu's Apply; an error sentence or null
  headerActions?: React.ReactNode; // builders: the table ⋯ menu (toolbar end)
  onAddField?: () => void; // builders: the "+" column header
  addRow?: () => Promise<boolean>; // edit: "+ Add record" under the grid
  adding?: boolean;
  createWith?: (cells: Record<string, import('@/lib/erp/types').CellValue | null>) => Promise<boolean>; // New record panel
  toolbarEnd?: React.ReactNode; // end of the toolbar
  phoneTop?: React.ReactNode; // phones: above the "Filter and sort" button
  overlays?: React.ReactNode; // dialogs / sheets, rendered once
};
