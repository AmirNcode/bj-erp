import { describe, expect, it } from 'vitest';
import { linkTargetGroups } from '@/app/[locale]/(app)/erp/_components/build/linkTargets';
import type { ErpModule, ErpTableSummary } from '@/lib/erp/types';

const m = (id: string, position: number, retired = false): ErpModule => ({ id, name_fa: id, name_en: null, position, retired });
const tb = (id: string, module_id: string, retired = false): ErpTableSummary =>
  ({ id, module_id, name_fa: id, name_en: null, position: 0, retired, access: 'edit' });

describe('linkTargetGroups', () => {
  it('orders by module, leaves out host, retired tables and modules, drops empty modules', () => {
    const out = linkTargetGroups(
      [m('m2', 2), m('m1', 1), m('m3', 3, true), m('m4', 4)],
      [tb('a', 'm1'), tb('host', 'm1'), tb('b', 'm2'), tb('c', 'm2', true), tb('d', 'm3'), tb('e', 'm4', false)].filter((x) => x.id !== 'e'),
      'host',
    );
    expect(out.map((g) => g.module.id)).toEqual(['m1', 'm2']);
    expect(out[0].tables.map((x) => x.id)).toEqual(['a']);
    expect(out[1].tables.map((x) => x.id)).toEqual(['b']);
  });
});
