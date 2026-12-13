'use server';

import { cookies } from 'next/headers';
import { localeRedirect } from '@/lib/i18n/redirect';
import { createClient } from '@/lib/supabase/server';
import { requireCaller } from '@/lib/auth/context';
import { invalidateAppCache } from '@/lib/cache/invalidate-app';
import { dbErr, type DbErrorResult } from '@/lib/errors/db-error';
import { LOCALE_COOKIE, LOCALE_COOKIE_ATTRS } from '@/lib/i18n/locale';
import { isFontStep, type FontStep } from '@/lib/prefs/fontScale';
import { VIEW_AS_COOKIE } from '@/lib/supabase/constants';

export type UpdatePrefsResult = { ok: true } | DbErrorResult;

/**
 * Self-update the caller's language and text-size preferences. Persian is the only calendar,
 * so `calendar_pref` is deliberately no longer accepted by the application.
 */
export async function updateMyPrefs(input: {
  languagePref?: 'fa' | 'en';
  fontStep?: FontStep;
}): Promise<UpdatePrefsResult> {
  const c = await requireCaller();
  if (!c.ok) return c;

  const patch: { language_pref?: string; font_step?: number } = {};
  if (input.languagePref === 'fa' || input.languagePref === 'en') {
    patch.language_pref = input.languagePref;
  }
  if (isFontStep(input.fontStep)) patch.font_step = input.fontStep;
  if (Object.keys(patch).length === 0) {
    return dbErr('not permitted to update these fields');
  }

  const { data, error } = await c.supabase
    .from('profiles')
    .update(patch)
    .eq('id', c.user.id)
    .select('id');
  if (error) return dbErr(error.message);
  if (!data || data.length !== 1) return dbErr('profile was not updated');

  // FR-34: mirror the choice into the cookie the middleware reads, in the same
  // action as the database write. The JWT's `app_locale` claim carries the same
  // value but only refreshes on a new token (≤1 h), which is far too slow for a
  // setting the user just changed and expects to see immediately.
  if (patch.language_pref) {
    const store = await cookies();
    store.set(LOCALE_COOKIE, patch.language_pref, LOCALE_COOKIE_ATTRS);
  }

  // Language changes how every page renders — drop all cached app data.
  invalidateAppCache();
  return { ok: true };
}

/**
 * Clear the session and return to the login page.
 *
 * View as (FR-86): GoTrue is not behind the read-only hook, so while the cookie
 * exists this would sign the admin out. Do nothing instead. The return stays
 * `void`: set-password/page.tsx binds this as a form action.
 */
export async function signOut(locale: string): Promise<void> {
  if ((await cookies()).get(VIEW_AS_COOKIE)?.value) return;
  const supabase = await createClient();
  await supabase.auth.signOut();
  localeRedirect('/login', locale);
}

export type ChangePasswordResult = { ok: true } | DbErrorResult;

/** Self-service password change. The RPC verifies the current password in-DB. */
export async function changeMyPassword(
  current: string,
  next: string
): Promise<ChangePasswordResult> {
  const c = await requireCaller();
  if (!c.ok) return c;

  const { error } = await c.supabase.rpc('app_change_my_password', {
    p_current: current,
    p_new: next,
  });
  if (error) return dbErr(error.message);
  return { ok: true };
}

/**
 * First-login password (FR-50). Only for a flagged account; the RPC refuses
 * otherwise and refuses the issued password itself. The caller then leaves the
 * set-password screen, so drop the cached profile that still carries the flag.
 */
export async function setInitialPassword(next: string): Promise<ChangePasswordResult> {
  const c = await requireCaller();
  if (!c.ok) return c;

  const { error } = await c.supabase.rpc('app_set_initial_password', { p_new: next });
  if (error) return dbErr(error.message);

  invalidateAppCache();
  return { ok: true };
}
