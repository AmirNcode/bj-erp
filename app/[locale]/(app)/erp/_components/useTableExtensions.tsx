import type { GridExtensions, TableCtx } from './grid/types';

/** Editing, row panel and builder menus plug in here; the grid reads only what is returned. */
// eslint-disable-next-line @typescript-eslint/no-unused-vars
export function useTableExtensions(ctx: TableCtx): GridExtensions {
  return {};
}
