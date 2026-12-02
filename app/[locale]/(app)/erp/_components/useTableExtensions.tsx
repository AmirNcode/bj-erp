import type { GridExtensions, TableCtx } from './grid/types';
import { useGridEditing } from './grid/useGridEditing';

/** Editing, row panel and builder menus plug in here; the grid reads only what is returned. */
export function useTableExtensions(ctx: TableCtx): GridExtensions {
  const edit = useGridEditing(ctx);
  return {
    editing: edit.editing,
    startEdit: edit.startEdit,
    renderEditor: edit.renderEditor,
    renderCellNote: edit.renderCellNote,
    onCellKey: edit.onCellKey,
    rowSelection: edit.rowSelection,
    headerActions: edit.addRowButton,
    toolbarEnd: edit.deleteButton,
    phoneTop: edit.phoneAddButton,
    overlays: edit.dialogs,
  };
}
