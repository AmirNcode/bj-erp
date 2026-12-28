'use server';

/** FR-106 Admin › User Feedback. Every database function refuses anyone but the admin as well. */

import { ADMIN_LOCALE } from '@/lib/admin/locale';
import type { FeedbackPage } from '@/lib/admin/types';
import { requireCaller } from '@/lib/auth/context';
import { invalidateAppCache } from '@/lib/cache/invalidate-app';
import { dbErr, type DbErrorResult } from '@/lib/errors/db-error';

const requireAdmin = () => requireCaller({ anyOf: ['admin'] });
const adminErr = (raw: string) => dbErr(raw, { locale: ADMIN_LOCALE });

/** 50 items, newest first; `before` is the previous page's `next`, unchanged. */
export async function getFeedback(before: string | null): Promise<{ ok: true; page: FeedbackPage } | DbErrorResult> {
  const c = await requireAdmin();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_admin_feedback', before ? { p_before: before } : {});
  if (error) return adminErr(error.message);
  return { ok: true, page: data as unknown as FeedbackPage };
}

export async function setFeedbackSaved(id: string, saved: boolean): Promise<{ ok: true } | DbErrorResult> {
  const c = await requireAdmin();
  if (!c.ok) return c;
  const { error } = await c.supabase.rpc('app_admin_feedback_save', { p_id: id, p_saved: saved });
  // P0002: cleared meanwhile, in another tab.
  if (error) return adminErr(error.code === 'P0002' ? 'feedback: gone' : error.message);
  invalidateAppCache();
  return { ok: true };
}

/** Clears every unsaved item up to `upto`, the raw time of the newest item the admin has seen. */
export async function clearFeedback(upto: string): Promise<{ ok: true; count: number } | DbErrorResult> {
  const c = await requireAdmin();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_admin_feedback_clear', { p_upto: upto });
  if (error) return adminErr(error.message);
  invalidateAppCache();
  return { ok: true, count: data ?? 0 };
}
