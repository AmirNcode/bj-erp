'use server';

/**
 * User feedback (FR-106): any signed-in person sends a short text with up to 3 screenshots.
 * Everything is checked again by app_submit_feedback. The text and the images must never reach a log.
 */

import { cookies, headers } from 'next/headers';
import { requireCaller } from '@/lib/auth/context';
import { dbErr, type DbErrorResult } from '@/lib/errors/db-error';
import { MAX_SCREENSHOTS, MAX_STORED_BYTES } from '@/lib/feedback/image';
import { bodyLength, cleanBody, MAX_BODY, type FeedbackClientMeta } from '@/lib/feedback/meta';
import { VIEW_AS_COOKIE } from '@/lib/supabase/constants';

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Base64 of a JPEG (`FF D8 FF` = `/9j/`) within the size limit. */
function isJpeg(value: unknown): value is string {
  if (typeof value !== 'string' || value.length % 4 !== 0 || value.length > 546_136) return false;
  if (!/^\/9j\/[A-Za-z0-9+/]*={0,2}$/.test(value)) return false;
  const padding = value.endsWith('==') ? 2 : value.endsWith('=') ? 1 : 0;
  return (value.length / 4) * 3 - padding <= MAX_STORED_BYTES;
}

export async function submitFeedback(input: {
  id: string;
  body: string;
  /** Objects on purpose: React counts the characters of strings held directly in a list and refuses the call past 1,000,000. */
  images: { base64: string }[];
  client: FeedbackClientMeta;
}): Promise<{ ok: true } | DbErrorResult> {
  // The database refuses too: a view makes every request read-only.
  if ((await cookies()).has(VIEW_AS_COOKIE)) return dbErr('read-only transaction');
  const c = await requireCaller();
  if (!c.ok) return c;

  const body = typeof input.body === 'string' ? cleanBody(input.body) : '';
  const length = bodyLength(body);
  if (
    !UUID_RE.test(input.id) || length < 1 || length > MAX_BODY ||
    !Array.isArray(input.images) || input.images.length > MAX_SCREENSHOTS || !input.images.every((i) => isJpeg(i?.base64))
  ) {
    return dbErr('feedback: invalid input');
  }

  const { page, locale, screen, window, display } = input.client ?? {};
  const { error } = await c.supabase.rpc('app_submit_feedback', {
    p_id: input.id,
    p_body: body,
    p_meta: {
      page, locale, screen, window, display,
      app_version: process.env.APP_VERSION || 'dev',
      user_agent: (await headers()).get('user-agent') ?? '',
    },
    p_images: input.images.map((i) => i.base64),
  });
  if (!error) return { ok: true };
  if (/^feedback: |^cannot execute .* read-only transaction$|^view-as refused$/.test(error.message)) return dbErr(error.message);
  // dbErr would log an unknown message, and that could quote the text.
  console.error('[feedback] send failed, code', error.code);
  return dbErr('feedback: failed');
}
