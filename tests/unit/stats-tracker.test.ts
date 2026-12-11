import { afterEach, describe, expect, it } from 'vitest';
import {
  STATS_BEFORE_SEND,
  STATS_BEFORE_SEND_JS,
  STATS_OFF_FLAG,
  STATS_RECORDER_LOADER_JS,
  scrubRecorderUpload,
  shapeAddress,
  recorderSettings,
  statsForwardHeaders,
  statsIdJs,
} from '@/lib/stats/tracker';

type BeforeSend = (type: string, payload: Record<string, unknown>) => Record<string, unknown> | null;
const w = window as unknown as Record<string, unknown>;

function beforeSend(): BeforeSend {
  // The filter is printed into the page as a string; run it the same way.
  new Function(STATS_BEFORE_SEND_JS)();
  return w[STATS_BEFORE_SEND] as BeforeSend;
}

afterEach(() => {
  delete w[STATS_OFF_FLAG];
  delete w[STATS_BEFORE_SEND];
});

describe('before-send filter', () => {
  const uuid = '1b2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d';

  it('turns UUID and number path segments into [id]', () => {
    const out = beforeSend()('event', { url: `/sales/records/${uuid}`, referrer: '' });
    expect(out?.url).toBe('/sales/records/[id]');
    expect(beforeSend()('event', { url: '/en/manage/employees/42/edit' })?.url).toBe('/en/manage/employees/[id]/edit');
    expect(beforeSend()('event', { url: `https://bjeng.app/erp/t/${uuid}` })?.url).toBe('https://bjeng.app/erp/t/[id]');
  });

  it('keeps digits inside a segment (not an id on its own)', () => {
    expect(beforeSend()('event', { url: '/help/v2' })?.url).toBe('/help/v2');
  });

  it('drops query strings except tab, stage and view, with ids shaped', () => {
    const out = beforeSend()('event', { url: `/sales/records/${uuid}?stage=${uuid}&q=ali&tab=items#x` });
    expect(out?.url).toBe('/sales/records/[id]?stage=[id]&tab=items');
    expect(beforeSend()('event', { url: '/manage/employees?search=09121234567' })?.url).toBe('/manage/employees');
    expect(beforeSend()('event', { url: '/x?tab=a%20b' })?.url).toBe('/x');
  });

  it('keeps no query string on the referrer', () => {
    const out = beforeSend()('event', { url: '/home', referrer: `https://bjeng.app/manage/employees/7?tab=x` });
    expect(out?.referrer).toBe('https://bjeng.app/manage/employees/[id]');
  });

  it('passes identify payloads through, address shaped', () => {
    const out = beforeSend()('identify', { url: '/home/', data: { id: '1234' } });
    expect(out).toEqual({ url: '/home/', referrer: undefined, data: { id: '1234' } });
  });

  it('sends nothing while viewing as someone', () => {
    const send = beforeSend();
    w[STATS_OFF_FLAG] = true;
    expect(send('event', { url: '/home' })).toBeNull();
  });
});

describe('statsForwardHeaders', () => {
  it('never forwards cookies or authorization, and sets the visitor address', () => {
    const incoming = new Headers({
      cookie: 'bj-auth=secret',
      authorization: 'Bearer x',
      'content-type': 'application/json',
      'user-agent': 'UA',
      'accept-language': 'fa',
      'x-umami-cache': 'tok',
      'x-forwarded-for': '6.6.6.6',
    });
    const out = statsForwardHeaders(incoming, '5.6.7.8');
    expect(out.get('cookie')).toBeNull();
    expect(out.get('authorization')).toBeNull();
    expect(out.get('x-forwarded-for')).toBe('5.6.7.8');
    expect(out.get('content-type')).toBe('application/json');
    expect(out.get('user-agent')).toBe('UA');
    expect(out.get('accept-language')).toBe('fa');
    expect(out.get('x-umami-cache')).toBe('tok');
  });

  it('drops a missing or malformed visitor address (no client-supplied fallback)', () => {
    const incoming = new Headers({ 'x-forwarded-for': '6.6.6.6' });
    expect(statsForwardHeaders(incoming, null).get('x-forwarded-for')).toBeNull();
    expect(statsForwardHeaders(incoming, '1.2.3.4, 9.9.9.9').get('x-forwarded-for')).toBeNull();
    expect(statsForwardHeaders(incoming, '2001:db8::1').get('x-forwarded-for')).toBe('2001:db8::1');
  });
});

describe('recorderSettings', () => {
  it('keeps known fields only and pins mask level to moderate unless strict', () => {
    expect(recorderSettings({ enabled: true, maskLevel: 'none', secret: 1, sampleRate: 1 })).toEqual({
      enabled: true,
      maskLevel: 'moderate',
      sampleRate: 1,
    });
    expect(recorderSettings({ enabled: true }).maskLevel).toBe('moderate');
    expect(recorderSettings({ enabled: true, maskLevel: 'strict' }).maskLevel).toBe('strict');
  });

  it('answers off for junk', () => {
    expect(recorderSettings(null)).toEqual({ enabled: false });
    expect(recorderSettings('x')).toEqual({ enabled: false });
    expect(recorderSettings([1])).toEqual({ enabled: false });
  });
});

describe('scrubRecorderUpload', () => {
  it('accepts record and heatmap uploads with events', () => {
    const body = JSON.stringify({ type: 'record', payload: { website: 'w', events: [{ a: 1 }] } });
    expect(scrubRecorderUpload(body)).toBe(body);
    const heat = JSON.stringify({ type: 'heatmap', payload: { events: [{ x: 1 }] } });
    expect(scrubRecorderUpload(heat)).toBe(heat);
  });

  it('drops anything else', () => {
    expect(scrubRecorderUpload('not json')).toBeNull();
    expect(scrubRecorderUpload(JSON.stringify({ type: 'event', payload: { events: [1] } }))).toBeNull();
    expect(scrubRecorderUpload(JSON.stringify({ type: 'record', payload: { events: [] } }))).toBeNull();
    expect(scrubRecorderUpload(JSON.stringify({ type: 'record' }))).toBeNull();
  });

  const uuid = '1b2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d';
  const scrubbed = (payload: unknown) =>
    JSON.parse(scrubRecorderUpload(JSON.stringify({ type: 'record', payload })) ?? 'null').payload;

  it('shapes heatmap and replay addresses like page views', () => {
    const out = scrubbed({
      events: [
        { url: `https://bjeng.app/sales/records?q=ali%20rezaei&tab=open` },
        { type: 4, data: { href: `https://bjeng.app/sales/records/${uuid}?stage=${uuid}`, width: 1 } },
        { type: 2, data: { node: { attributes: { href: '/manage/employees/42?search=0912' } } } },
      ],
    });
    expect(out.events[0].url).toBe('https://bjeng.app/sales/records?tab=open');
    expect(out.events[1].data.href).toBe('https://bjeng.app/sales/records/[id]?stage=[id]');
    expect(out.events[2].data.node.attributes.href).toBe('/manage/employees/[id]');
  });

  it('cleans queries inside snapshot fragments, leaves page text alone', () => {
    const fragment = `{"attributes":{"href":"/sales/records?q=secret+text"},"text":"Ali Rezaei 1042 and/or ok?"}`;
    const out = scrubbed({ events: [{ type: 'umami:rrweb-event-fragment', data: fragment }] });
    expect(out.events[0].data).toBe(`{"attributes":{"href":"/sales/records"},"text":"Ali Rezaei 1042 and/or ok?"}`);
    expect(scrubbed({ events: [{ text: 'Leave 12/3 approved' }] }).events[0].text).toBe('Leave 12/3 approved');
  });

  it('finds an address after a query with no address before it', () => {
    expect(scrubbed({ events: [{ data: 'x?a=b/c?q=secret' }] }).events[0].data).toBe('x?a=b/c');
    expect(scrubbed({ events: [{ data: 'ok?a=1 then "/s?q=secret"' }] }).events[0].data).toBe('ok?a=1 then "/s"');
  });

  it('stays fast on hostile uploads (the route is open to anyone)', () => {
    const n = 280_000;
    const hostile = [
      '/a'.repeat(n) + '?x', // the input that made the first regex quadratic
      '/a'.repeat(n) + '?x\n',
      'x?a=b'.repeat(n / 2),
      '/'.repeat(n) + '?a=1' + ' '.repeat(n),
      '?a='.repeat(n / 2),
      'x?a='.repeat(n / 2) + '/c?q=1',
    ];
    for (const h of hostile) {
      const t = performance.now();
      scrubbed({ events: [{ data: h }, { data: 'z ' + h }] });
      expect(performance.now() - t).toBeLessThan(500);
    }
  });

  it('cleans several embedded addresses and keeps the text between them', () => {
    const out = scrubbed({ events: [{ data: 'a "/x?q=1" b "https://bjeng.app/y/7?tab=t&q=2" c and/or?' }] });
    expect(out.events[0].data).toBe('a "/x" b "https://bjeng.app/y/[id]?tab=t" c and/or?');
  });

  it('matches the browser filter on the same addresses', () => {
    const send = beforeSend();
    for (const u of [
      `/sales/records/${uuid}?stage=${uuid}&q=ali&tab=items#x`,
      '/manage/employees?search=09121234567',
      '/en/manage/employees/42/edit',
      '/x?tab=a%20b',
      `https://bjeng.app/erp/t/${uuid}`,
      '/help/v2',
    ]) {
      expect(shapeAddress(u)).toBe(send('event', { url: u })?.url);
    }
  });
});

describe('recorder loader', () => {
  it('does not start off the live host, while viewing as someone, or on print pages', () => {
    const before = document.head.querySelectorAll('script[src="/stats/recorder.js"]').length;
    new Function(STATS_RECORDER_LOADER_JS)(); // jsdom host is localhost
    w[STATS_OFF_FLAG] = true;
    new Function(STATS_RECORDER_LOADER_JS)();
    expect(document.head.querySelectorAll('script[src="/stats/recorder.js"]').length).toBe(before);
    expect(STATS_RECORDER_LOADER_JS).toContain('"bjeng.app"');
    expect(STATS_RECORDER_LOADER_JS).toContain('print');
  });
});

describe('personnel number on every report', () => {
  afterEach(() => {
    delete w.bjStatsId;
  });

  it('puts the number set by the layout on each payload as id', () => {
    new Function(statsIdJs('1042'))();
    expect(beforeSend()('event', { url: '/home' })?.id).toBe('1042');
  });

  it('sends no id before sign-in', () => {
    expect(beforeSend()('event', { url: '/login' })?.id).toBeUndefined();
  });

  it('drops a stale id the tracker kept after sign-out', () => {
    const out = beforeSend()('event', { url: '/login', id: 'old' });
    expect(out).not.toHaveProperty('id');
    w.bjStatsId = '';
    expect(beforeSend()('event', { url: '/login', id: 'old' })).not.toHaveProperty('id');
  });

  it('replaces a stale id with the signed-in number', () => {
    new Function(statsIdJs('2001'))();
    expect(beforeSend()('event', { url: '/home', id: 'old' })?.id).toBe('2001');
  });

  it('can never close the script tag', () => {
    expect(statsIdJs('</script><script>alert(1)')).not.toContain('</script');
    new Function(statsIdJs('a</b'))();
    expect(w.bjStatsId).toBe('a</b');
  });
});

describe('vendored recorder upload size', () => {
  // Liara → stats server: uploads past ~50 KB stall and never arrive (timed
  // 2026-12-11), so the full page snapshot was lost and every replay showed
  // "Replay unavailable". The recorder's own size cap (minified as m=…) is
  // lowered to 20 KB; it splits bigger events into fragments Umami rejoins.
  it('caps each recorder upload at 20 KB', async () => {
    const { readFileSync } = await import('node:fs');
    const src = readFileSync('public/stats/recorder.js', 'utf8');
    expect(src).toContain('m=2e4,');
    expect(src).not.toContain('m=5e5');
  });
});
