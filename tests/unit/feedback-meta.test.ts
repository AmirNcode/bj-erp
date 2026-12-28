import { describe, expect, it } from 'vitest';
import { bodyLength, cleanBody, feedbackPage } from '@/lib/feedback/meta';

describe('feedbackPage', () => {
  it('drops the language and every query key that is not on the list', () => {
    expect(feedbackPage('/en/sales/x', '?tab=a&q=secret&m=1')).toBe('/sales/x?tab=a&m=1');
    expect(feedbackPage('/fa', '')).toBe('/');
    expect(feedbackPage('/request', '?form=2')).toBe('/request?form=2');
    expect(feedbackPage('/english', '')).toBe('/english');
  });
  it('drops listed keys with free text or a long value', () => {
    expect(feedbackPage('/x', `?tab=علی&view=a%20b&stage=${'s'.repeat(65)}&m=ok-1_2`)).toBe('/x?m=ok-1_2');
  });
});

describe('cleanBody', () => {
  it('removes control characters and keeps half-spaces, line breaks and tabs', () => {
    expect(cleanBody('\u0000می\u200cروم\nدو ')).toBe('می\u200cروم\nدو');
    expect(cleanBody('a\u001b[31m\r\nb\tc\u0085')).toBe('a[31m\nb\tc');
    expect(cleanBody(' \n ')).toBe('');
  });
  it('counts like char_length() in Postgres', () => {
    expect(bodyLength('😀')).toBe(1);
    expect(bodyLength('می\u200cروم')).toBe(6);
  });
});
