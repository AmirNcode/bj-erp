import type { ErpModule, ErpTableSummary } from '@/lib/erp/types';

/** Tables a new Link field may point at, grouped by module (host table, retired tables / modules and empty modules left out). */
export function linkTargetGroups(modules: ErpModule[], tables: ErpTableSummary[], hostId: string):
  { module: ErpModule; tables: ErpTableSummary[] }[] {
  return [...modules]
    .filter((m) => !m.retired)
    .sort((a, b) => a.position - b.position)
    .map((module) => ({
      module,
      tables: tables.filter((x) => x.module_id === module.id && !x.retired && x.id !== hostId)
        .sort((a, b) => a.position - b.position),
    }))
    .filter((g) => g.tables.length > 0);
}
