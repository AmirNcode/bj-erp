/** Table page sections (docs/ERP-UI.md §5): Data and Access belong to one table, Forms and Automations to its module. */
export type Section = 'data' | 'forms' | 'automations' | 'access';

export const MODULE_LEVEL: Section[] = ['forms', 'automations'];

/** The section of a table page path: the segment after `/t/<tableId>` (an automation's own page stays under Automations). */
export const sectionOf = (pathname: string): Section => {
  const parts = pathname.split('/').filter(Boolean);
  const i = parts.lastIndexOf('t');
  const s = i >= 0 ? parts[i + 2] : parts.pop();
  return s === 'forms' || s === 'automations' || s === 'access' ? s : 'data';
};

export const sectionPath = (tableId: string, s: Section) => `/erp/t/${tableId}${s === 'data' ? '' : `/${s}`}`;
