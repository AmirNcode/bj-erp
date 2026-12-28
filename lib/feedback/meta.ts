/** Text and page details of a feedback item (FR-106). Shared by the browser and the server action. */

export const MAX_BODY = 2000;

/** What the browser reports about itself. Claims, not facts: the admin tab labels them "reported". */
export type FeedbackClientMeta = {
  page: string;
  locale: string;
  screen: string;
  window: string;
  display: 'browser' | 'standalone';
};

/** Query keys that say which part of a page was open. Anything else could hold private data. */
const PAGE_KEYS = ['tab', 'stage', 'view', 'form', 'm'];

/** The path without its language, plus the known query keys. */
export function feedbackPage(pathname: string, search: string): string {
  const path = pathname.replace(/^\/(?:fa|en)(?=\/|$)/, '') || '/';
  const query = [...new URLSearchParams(search)].filter(
    ([key, value]) => PAGE_KEYS.includes(key) && /^[A-Za-z0-9_-]{1,64}$/.test(value)
  );
  return query.length ? `${path}?${new URLSearchParams(query)}` : path;
}

/** Same cleaning as app_submit_feedback: no control characters except line breaks and tabs, trimmed. */
export function cleanBody(raw: string): string {
  return raw
    .replace(/\r\n/g, '\n')
    .replace(/[\u0000-\u0008\u000b-\u001f\u007f-\u009f]/g, '')
    .trim();
}

/** Characters as Postgres char_length() counts them: an emoji is one. */
export function bodyLength(s: string): number {
  return [...s].length;
}
