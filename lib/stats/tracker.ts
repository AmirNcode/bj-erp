/**
 * Usage statistics and session replays: self-hosted Umami on the owner's home
 * server (https://stats.datafort.ca), the same server as TEMEX. Owner + CEO
 * decisions (2026-12-10): page views, session replays and heatmaps, replays at
 * mask level "moderate" (typed input masked, page text recorded), sessions
 * tagged with the personnel number. Plan: docs/plans/2026-12-10-umami-analytics.md.
 *
 * Browsers never talk to the stats server, which keeps ad blockers and network
 * filtering out of the picture and the home server's address out of the page:
 *
 * - The tracker and recorder are copies in `public/stats/` (Umami 3.5.0), not
 *   loaded from the stats server, so that server can never run code in bj.
 *   Upgrading Umami does not change them — copy the new files over them.
 * - They derive their endpoints from their own address, so they report to
 *   `/stats/api/*` here (`app/stats/api/...`), which passes on the body and the
 *   headers in `statsForwardHeaders` — never cookies: the `bj-auth` session
 *   cookie rides every same-origin request, the reports included.
 */
export const STATS_ORIGIN = 'https://stats.datafort.ca';

/**
 * The site's ID in Umami (Websites → bjeng.app). Not a secret: it is printed
 * in every page. Empty turns tracking and replays off entirely.
 */
export const STATS_WEBSITE_ID = '37c51425-3362-4b5b-9493-3f5e433d9d5f';

/** Only the live site reports; the LAN test stacks and dev builds stay out of the numbers. */
export const STATS_DOMAINS = 'bjeng.app';

/** The window function Umami calls before sending each event. */
export const STATS_BEFORE_SEND = 'bjStatsBeforeSend';

/**
 * Set by an inline script in the (app) layout while an admin is viewing as
 * someone (FR-86): nothing is sent, so the admin's clicks are never filed
 * under that person. View as starts and ends with a full page load.
 */
export const STATS_OFF_FLAG = 'bjStatsOff';
export const STATS_OFF_JS = `window.${STATS_OFF_FLAG} = true;`;

/**
 * The signed-in person's personnel number (owner, 2026-12-10: number only,
 * never the name). The (app) layout prints it inline (`statsIdJs`), so it is
 * set before the tracker's first page view; `StatsIdentify` sets it again after
 * a sign-in without a full page load. The filter puts it on every report as
 * Umami's Distinct ID, so the visit — and the replay, which joins the
 * tracker's session — can be found by number.
 */
export const STATS_ID_GLOBAL = 'bjStatsId';

/** Inline script setting `STATS_ID_GLOBAL`; `<` escaped so the value can never close the script tag. */
export function statsIdJs(personnelNo: string): string {
  return `window.${STATS_ID_GLOBAL} = ${JSON.stringify(personnelNo).replace(/</g, '\\u003c')};`;
}

/** Query keys that hold UI state only (tabs, Sales stage pages, views); every other key is dropped. */
export const STATS_KEPT_QUERY = ['tab', 'stage', 'view'] as const;

/**
 * Runs in the browser before every event leaves the page.
 *
 * - Nothing is sent while viewing as someone (`STATS_OFF_FLAG`).
 * - Every report carries the personnel number as `id` once it is known
 *   (`STATS_ID_GLOBAL`); none on the sign-in pages. The id always comes from
 *   the global: the tracker remembers the last `identify` and would otherwise
 *   keep sending it after a sign-out by client navigation.
 * - UUID and all-digit path segments become `[id]`, so one screen is one row
 *   in the reports (`/sales/records/[id]`), whichever record was open.
 * - Query strings are dropped except `STATS_KEPT_QUERY` (their values get the
 *   same `[id]` rule: `?stage=<uuid>`). The referrer keeps no query string.
 *
 * A string, not a function, because it is printed into the page as-is;
 * `tests/unit/stats-tracker.test.ts` runs it to prove each rule.
 */
export const STATS_BEFORE_SEND_JS = `window.${STATS_BEFORE_SEND} = function (type, payload) {
  if (window.${STATS_OFF_FLAG}) return null;
  if (typeof window.${STATS_ID_GLOBAL} === "string" && window.${STATS_ID_GLOBAL}) payload.id = window.${STATS_ID_GLOBAL};
  else delete payload.id;
  var ids = function (s) {
    return s
      .replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi, "[id]")
      .replace(/\\/\\d+(?=\\/|$)/g, "/[id]");
  };
  var kept = function (u) {
    var q = u.replace(/#.*$/, "").split("?")[1];
    if (!q) return "";
    var keep = q.split("&").filter(function (p) {
      return /^(${STATS_KEPT_QUERY.join('|')})=[A-Za-z0-9_-]{1,64}$/.test(p);
    });
    return keep.length ? "?" + ids(keep.join("&")) : "";
  };
  var path = function (u) {
    if (typeof u !== "string" || !u) return u;
    return ids(u.replace(/[?#].*$/, ""));
  };
  if (typeof payload.url === "string" && payload.url) payload.url = path(payload.url) + kept(payload.url);
  payload.referrer = path(payload.referrer);
  return payload;
};`;

/** A page-view report is a few hundred bytes; anything near this is not one. */
export const STATS_MAX_BODY_BYTES = 16 * 1024;

/** One recorder upload is at most ~500 KB of rrweb events (a page snapshot). */
export const STATS_MAX_RECORD_BYTES = 600 * 1024;

/**
 * The only request headers passed to the stats server. Cookie and
 * Authorization are absent on purpose (see the file comment).
 *
 * `x-forwarded-for` carries the visitor's own address, read from Caddy's
 * `X-BJ-Client-IP` — the stats server places visitors by its first entry
 * (CLIENT_IP_HEADER=x-forwarded-for there).
 */
const STATS_FORWARDED = ['content-type', 'user-agent', 'accept-language', 'x-umami-cache'] as const;

export function statsForwardHeaders(incoming: Pick<Headers, 'get'>, visitorAddress: string | null): Headers {
  const out = new Headers();
  for (const name of STATS_FORWARDED) {
    const value = incoming.get(name);
    if (value) out.set(name, value);
  }
  const ip = visitorAddress?.trim();
  if (ip && /^[0-9a-fA-F:.]{2,45}$/.test(ip)) out.set('x-forwarded-for', ip);
  return out;
}

/** The recorder's settings fields; anything else in the stats server's answer is dropped. */
export const STATS_RECORDER_FIELDS = [
  'enabled',
  'replayEnabled',
  'heatmapEnabled',
  'sampleRate',
  'heatmapSampleRate',
  'maskLevel',
  'maxDuration',
  'blockSelector',
] as const;

/**
 * Keeps the known settings and pins masking: "strict" (all text masked) is let
 * through, anything else becomes "moderate" (typed input masked) — the owner's
 * choice — so the Umami UI can only make it stricter.
 */
export function recorderSettings(upstream: unknown): Record<string, unknown> {
  if (!upstream || typeof upstream !== 'object' || Array.isArray(upstream)) return { enabled: false };
  const out: Record<string, unknown> = {};
  for (const key of STATS_RECORDER_FIELDS) {
    const v = (upstream as Record<string, unknown>)[key];
    if (v !== undefined) out[key] = v;
  }
  out.maskLevel = out.maskLevel === 'strict' ? 'strict' : 'moderate';
  return out;
}

const UUID_RE = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi;
const KEPT_QUERY_RE = new RegExp(`^(${STATS_KEPT_QUERY.join('|')})=[A-Za-z0-9_-]{1,64}$`);

function shapeIds(s: string): string {
  return s.replace(UUID_RE, '[id]').replace(/\/\d+(?=\/|$)/g, '/[id]');
}

/**
 * One address shaped like the browser filter does for page views (the two are
 * compared on the same cases in `tests/unit/stats-tracker.test.ts`): UUID and
 * all-digit path segments → `[id]`, query dropped except `STATS_KEPT_QUERY`,
 * hash dropped.
 */
export function shapeAddress(u: string): string {
  const base = u.replace(/[?#].*$/, '');
  const q = u.replace(/#.*$/, '').split('?')[1];
  const keep = q ? q.split('&').filter((p) => KEPT_QUERY_RE.test(p)) : [];
  return shapeIds(base) + (keep.length ? '?' + shapeIds(keep.join('&')) : '');
}

/** A whole string that is an address: absolute http(s), protocol-relative or a root path, no spaces. */
const WHOLE_ADDRESS_RE = /^(?:https?:\/\/|\/)[^\s"'<>\\]*$/i;
/** Characters that end an address inside other text (JSON quotes and escapes, markup, spaces, hash). */
function endsAddress(c: string): boolean {
  return c === '"' || c === "'" || c === '<' || c === '>' || c === '\\' || c === '#' || /\s/.test(c);
}

function isQueryKeyChar(c: string): boolean {
  return /[A-Za-z0-9_.-]/.test(c);
}

/**
 * Addresses inside other text — a replay snapshot too big for one upload is
 * sent as fragments of its JSON text, so its addresses sit inside strings.
 * Only ones carrying a `key=value` query are rewritten (their query is what
 * can hold typed text such as `?q=`); page text is otherwise left as recorded.
 *
 * A hand-written scan, not a regex: the route is open to anyone and an upload
 * is up to 600 KB, and the obvious regex backtracks quadratically on input
 * like `/a/a/a…?x` (security review, 2026-12-10). Every character is visited
 * a bounded number of times: the walk back from a `?` never passes the end
 * of the previous address.
 */
function scrubEmbeddedAddresses(s: string): string {
  let out = '';
  let copied = 0; // s[0..copied) is already in out
  let from = 0;
  let floor = 0; // the walk back never passes the end of the previous address
  for (;;) {
    const q = s.indexOf('?', from);
    if (q < 0) break;
    // `?key=`: key of 1–64 characters, then '='.
    let k = q + 1;
    while (k < s.length && k - q <= 64 && isQueryKeyChar(s[k])) k++;
    if (k === q + 1 || s[k] !== '=') {
      from = q + 1;
      continue;
    }
    // Back to the start of the token, never past what was already handled.
    let start = q;
    while (start > floor && !endsAddress(s[start - 1])) start--;
    const token = s.slice(start, q);
    const lower = token.slice(0, 8).toLowerCase();
    const slash = token.indexOf('/');
    const at = lower.startsWith('http://') || lower.startsWith('https://') ? start : slash < 0 ? -1 : start + slash;
    if (at < 0) {
      // No address before this `?` (`x?a=b/c?q=…`): look on from just after
      // it, and never walk back past it, so a later address in the same
      // token is still found and the scan stays linear.
      from = q + 1;
      floor = q + 1;
      continue;
    }
    // Forward to the end of the query.
    let end = k;
    while (end < s.length && !endsAddress(s[end])) end++;
    out += s.slice(copied, at) + shapeAddress(s.slice(at, end));
    copied = end;
    from = end;
    floor = end;
  }
  return copied === 0 ? s : out + s.slice(copied);
}

function scrubString(s: string): string {
  if (WHOLE_ADDRESS_RE.test(s)) return shapeAddress(s);
  return s.includes('?') ? scrubEmbeddedAddresses(s) : s;
}

function scrubDeep(value: unknown): unknown {
  if (typeof value === 'string') return scrubString(value);
  if (Array.isArray(value)) return value.map(scrubDeep);
  if (value && typeof value === 'object') {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value)) out[k] = scrubDeep(v);
    return out;
  }
  return value;
}

/**
 * The recorder upload as it may reach the stats server, or null to drop it.
 * Only the two upload types the recorder sends are accepted. The before-send
 * filter never sees these, so every address in them (heatmap `url`, the
 * replay's page address and link `href`s, address changes) is shaped here
 * with the same rules: without it `?q=<search text>` and record IDs reached
 * Umami. Page text itself is recorded as shown (mask level "moderate", by
 * choice); secrets on screen are kept out with `rr-block`.
 */
export function scrubRecorderUpload(body: string): string | null {
  let parsed: unknown;
  try {
    parsed = JSON.parse(body);
  } catch {
    return null;
  }
  if (!parsed || typeof parsed !== 'object') return null;
  const { type, payload } = parsed as { type?: unknown; payload?: { events?: unknown } };
  if ((type !== 'record' && type !== 'heatmap') || !payload || typeof payload !== 'object') return null;
  if (!Array.isArray(payload.events) || payload.events.length === 0) return null;
  return JSON.stringify({ type, payload: scrubDeep(payload) });
}

/**
 * Started by the layout instead of a plain script tag: only on the live host,
 * never on print pages or while viewing as someone.
 */
export const STATS_RECORDER_LOADER_JS = `(function () {
  if (window.${STATS_OFF_FLAG}) return;
  if (${JSON.stringify(STATS_DOMAINS.split(','))}.indexOf(location.hostname) < 0) return;
  if (/^(\\/en)?\\/print(\\/|$)/.test(location.pathname)) return;
  var s = document.createElement("script");
  s.src = "/stats/recorder.js";
  s.defer = true;
  s.setAttribute("data-website-id", ${JSON.stringify(STATS_WEBSITE_ID)});
  document.head.appendChild(s);
})();`;

/** Answers on the stats routes: never cached by a browser or proxy. */
export const STATS_NO_STORE = { 'Cache-Control': 'no-store' } as const;
