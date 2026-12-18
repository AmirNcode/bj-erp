/** Table page sections (docs/ERP-UI.md §5): Data and Access belong to one table, Forms and Automations to its module. */
export type Section = 'data' | 'forms' | 'automations' | 'access';

export const MODULE_LEVEL: Section[] = ['forms', 'automations'];

export const sectionOf = (pathname: string): Section => {
  const last = pathname.split('/').filter(Boolean).pop();
  return last === 'forms' || last === 'automations' || last === 'access' ? last : 'data';
};

export const sectionPath = (tableId: string, s: Section) => `/erp/t/${tableId}${s === 'data' ? '' : `/${s}`}`;
