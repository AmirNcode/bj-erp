import type { GridExtensions, TableCtx } from './grid/types';
import { useGridEditing } from './grid/useGridEditing';
import { useRowPanel } from './row/useRowPanel';
import { useBuilderUi } from './build/useBuilderUi';

/** Editing, row panel and builder menus plug in here; the grid reads only what is returned. */
export function useTableExtensions(ctx: TableCtx): GridExtensions {
  const edit = useGridEditing(ctx);
  const panel = useRowPanel(ctx);
  const build = useBuilderUi(ctx);
  return {
    onOpenRow: panel.open,
    editing: edit.editing,
    startEdit: edit.startEdit,
    renderEditor: edit.renderEditor,
    renderCellNote: edit.renderCellNote,
    onCellKey: edit.onCellKey,
    rowSelection: edit.rowSelection,
    headerMenu: build.headerMenu,
    headerActions: <>{edit.addRowButton}{build.tableMenu}</>,
    toolbarEnd: <>{build.addFieldButton}{edit.deleteButton}</>,
    phoneTop: edit.phoneAddButton,
    overlays: <>{edit.dialogs}{panel.sheet}{build.dialogs}</>,
  };
}
