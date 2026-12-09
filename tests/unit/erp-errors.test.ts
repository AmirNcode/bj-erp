import { describe, expect, it } from 'vitest';
import { parseErpError } from '@/lib/erp/errors';

describe('parseErpError', () => {
  it('maps each message prefix', () => {
    expect(parseErpError({ message: 'erp: not found', code: 'P0002' }).code).toBe('not_found');
    expect(parseErpError({ message: 'erp: forbidden', code: '42501' }).code).toBe('forbidden');
    expect(parseErpError({ message: 'erp: invalid input', code: '22023' }).code).toBe('invalid');
    expect(parseErpError({ message: 'erp: conflict', code: 'PT409' }).code).toBe('conflict');
  });
  it('maps SQLSTATE 25006 to read_only', () => {
    expect(parseErpError({ message: 'cannot execute INSERT in a read-only transaction', code: '25006' }).code).toBe('read_only');
  });
  it('anything else is unknown', () => {
    expect(parseErpError({ message: 'boom', code: 'XX000' })).toEqual({ code: 'unknown' });
    expect(parseErpError({})).toEqual({ code: 'unknown' });
  });
  it('reads reason, field_id, count and names from details', () => {
    const e = parseErpError({
      message: 'erp: invalid input',
      details: JSON.stringify({ reason: 'convert_failed', field_id: 'f1', count: 3, names: ['a', 'b'] }),
    });
    expect(e).toEqual({ code: 'invalid', reason: 'convert_failed', field_id: 'f1', count: 3, names: ['a', 'b'] });
  });
  it('reads conflicts', () => {
    const conflicts = [{ field_id: 'f', value: 'x', actor_name: 'Ali', at: '2026-12-01T00:00:00Z' }];
    const e = parseErpError({ message: 'erp: conflict', details: JSON.stringify({ reason: 'cell', conflicts }) });
    expect(e).toEqual({ code: 'conflict', reason: 'cell', conflicts });
  });
  it('bad JSON details give no extras', () => {
    expect(parseErpError({ message: 'erp: invalid input', details: 'not json {' })).toEqual({ code: 'invalid' });
    expect(parseErpError({ message: 'erp: invalid input', details: null })).toEqual({ code: 'invalid' });
  });
});

describe('busy conflict', () => {
  it('parses a deadlock conflict', () => {
    const e = parseErpError({ message: 'erp: conflict', code: 'PT409', details: JSON.stringify({ reason: 'busy', conflicts: [] }) });
    expect(e).toEqual({ code: 'conflict', reason: 'busy', conflicts: [] });
  });
});

describe('sub-form and link clash keys', () => {
  it('copies new_row and clash keys', () => {
    const e = parseErpError({ message: 'erp: invalid input', details: JSON.stringify({
      reason: 'link_single', field_id: 'f', names: ['C1', 'A'], new_row: 'n1',
      clash_field_id: 'g', clash_name_fa: 'شرکت فعلی', clash_name_en: 'Current company' }) });
    expect(e).toEqual({ code: 'invalid', reason: 'link_single', field_id: 'f', names: ['C1', 'A'], new_row: 'n1',
      clash_field_id: 'g', clash_name_fa: 'شرکت فعلی', clash_name_en: 'Current company' });
  });
  it('drops a null clash name', () => {
    const e = parseErpError({ message: 'erp: invalid input', details: JSON.stringify({
      reason: 'link_single', clash_field_id: 'g', clash_name_fa: 'x', clash_name_en: null }) });
    expect(e).toEqual({ code: 'invalid', reason: 'link_single', clash_field_id: 'g', clash_name_fa: 'x' });
  });
});

describe('max key', () => {
  it('copies a numeric max', () => {
    const e = parseErpError({ message: 'erp: invalid input', details: JSON.stringify({ reason: 'next_number_low', field_id: 'f1', max: 8150 }) });
    expect(e).toEqual({ code: 'invalid', reason: 'next_number_low', field_id: 'f1', max: 8150 });
  });
  it('drops a string max', () => {
    const e = parseErpError({ message: 'erp: invalid input', details: JSON.stringify({ reason: 'next_number_low', field_id: 'f1', max: '8150' }) });
    expect(e).toEqual({ code: 'invalid', reason: 'next_number_low', field_id: 'f1' });
  });
});
