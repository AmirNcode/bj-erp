import { describe, expect, it } from 'vitest';
import { formatFieldOptions, parseFieldOptions } from '@/lib/sales/fieldOptions';

describe('parseFieldOptions (line, Settings)', () => {
  it('splits on line breaks and trims', () => {
    expect(parseFieldOptions('Tender\n RFQ \r\nBudget\nEOI')).toEqual(['Tender', 'RFQ', 'Budget', 'EOI']);
  });
  it('keeps commas inside a value', () => {
    expect(parseFieldOptions('A, B\nC')).toEqual(['A, B', 'C']);
  });
  it('drops blanks and case-insensitive repeats', () => {
    expect(parseFieldOptions('\n Tender\n\ntender\nRFQ\n ')).toEqual(['Tender', 'RFQ']);
  });
  it('cuts values to 80 characters', () => {
    expect(parseFieldOptions('x'.repeat(100))).toEqual(['x'.repeat(80)]);
  });
  it('round-trips through formatFieldOptions', () => {
    const list = ['Tender', 'RFQ', 'Budget', 'EOI'];
    expect(parseFieldOptions(formatFieldOptions(list))).toEqual(list);
  });
});

describe('parseFieldOptions (comma, product column)', () => {
  it('splits on Latin and Persian commas, keeps order (first = default)', () => {
    expect(parseFieldOptions('Tender, RFQ ,Budget', 'comma')).toEqual(['Tender', 'RFQ', 'Budget']);
    expect(parseFieldOptions('مناقصه، استعلام', 'comma')).toEqual(['مناقصه', 'استعلام']);
  });
  it('drops blanks and repeats', () => {
    expect(parseFieldOptions(' , Tender,,tender, RFQ, ', 'comma')).toEqual(['Tender', 'RFQ']);
  });
  it('round-trips', () => {
    const list = ['A', 'B'];
    expect(parseFieldOptions(formatFieldOptions(list, 'comma'), 'comma')).toEqual(list);
  });
});
