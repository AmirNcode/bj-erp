import { describe, expect, it } from 'vitest';
import cases from '../fixtures/erp-phone-cases.json';
import { tidyText } from '@/lib/erp/cellInput';
import { formatPhone, phoneHref } from '@/lib/erp/phone';

describe('formatPhone', () => {
  it('runs the shared fixture: typed and already formatted', () => {
    for (const c of cases as { in: string; out: string }[]) {
      expect(formatPhone(c.in), c.in).toBe(c.out);
      expect(formatPhone(c.out), c.out).toBe(c.out);
    }
  });
  it('phoneHref keeps digits and a leading plus', () => {
    expect(phoneHref('+98-912-345-6789')).toBe('tel:+989123456789');
    expect(phoneHref('0912-345-6789')).toBe('tel:09123456789');
    expect(phoneHref('۰۹۱۲ ۳۴۵ ۶۷۸۹')).toBe('tel:09123456789');
  });
});

describe('tidyText phone', () => {
  it('returns the formatted value, refuses bad input', () => {
    expect(tidyText('phone', '۰۹۱۲ ۳۴۵ ۶۷۸۹')).toBe('0912-345-6789');
    expect(tidyText('phone', '  ')).toBe('');
    expect(tidyText('phone', '12a45')).toBeNull();
    expect(tidyText('phone', '123')).toBeNull();
  });

  it('keeps text that is not a phone number', () => {
    expect(formatPhone('call 09123456789')).toBe('call 09123456789');
  });
});
