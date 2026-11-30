import { describe, expect, it } from 'vitest';
import en from '@/messages/en.json';
import fa from '@/messages/fa.json';
import { BUILTIN_RECORD_FIELDS } from '@/lib/sales/builtinFields';

describe('BUILTIN_RECORD_FIELDS', () => {
  it('has unique keys', () => {
    const keys = BUILTIN_RECORD_FIELDS.map((b) => b.key);
    expect(new Set(keys).size).toBe(keys.length);
  });

  it('every key has a label in both languages', () => {
    for (const b of BUILTIN_RECORD_FIELDS) {
      expect((en.sales.field as Record<string, string>)[b.key], `en ${b.key}`).toBeTruthy();
      expect((fa.sales.field as Record<string, string>)[b.key], `fa ${b.key}`).toBeTruthy();
    }
  });
});
