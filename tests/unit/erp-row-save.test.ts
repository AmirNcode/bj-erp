import { describe, expect, it } from 'vitest';
import { mergeAfterSave } from '@/lib/erp/rowMerge';
import type { ErpRow } from '@/lib/erp/types';

const row = (version: number, cells: ErpRow['cells']): ErpRow => ({
  id: 'r', version, auto_no: null, cells, created_at: '', created_by: null, updated_at: '', updated_by: null,
});

describe('mergeAfterSave', () => {
  it('takes the server row when nothing is pending', () => {
    const server = row(3, { a: '1' });
    expect(mergeAfterSave(row(2, { a: 'x' }), server, new Set())).toBe(server);
  });
  it('keeps a pending cell local and the server version', () => {
    const m = mergeAfterSave(row(2, { a: 'mine', b: 'l' }), row(4, { a: 'old', b: 's', c: 'c' }), new Set(['a']));
    expect(m).toMatchObject({ version: 4, cells: { a: 'mine', b: 's', c: 'c' } });
  });
  it('keeps a pending cell absent when it is absent locally', () => {
    const m = mergeAfterSave(row(2, {}), row(4, { a: 'old' }), new Set(['a']));
    expect(m.cells).toEqual({});
  });
});
