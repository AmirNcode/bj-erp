import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

/**
 * The SQL test pastes tests/fixtures/erp-form-visibility-cases.json verbatim between its first pair of
 * `$fx$` markers. This keeps the two copies from drifting (TS and SQL must agree on every visibility case).
 */
describe('form visibility fixture sync', () => {
  it('tests/sql/erp-form-show-when.sql embeds the shared fixture unchanged', () => {
    const sql = readFileSync(join(process.cwd(), 'tests/sql/erp-form-show-when.sql'), 'utf8');
    const first = sql.indexOf('$fx$');
    const second = sql.indexOf('$fx$', first + 4);
    expect(first).toBeGreaterThan(-1);
    expect(second).toBeGreaterThan(first);
    const embedded = JSON.parse(sql.slice(first + 4, second));
    const shared = JSON.parse(
      readFileSync(join(process.cwd(), 'tests/fixtures/erp-form-visibility-cases.json'), 'utf8'),
    );
    expect(embedded).toEqual(shared);
  });
});
