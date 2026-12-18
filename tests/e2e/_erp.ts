/** Run with node scripts/erp-e2e.mjs. The shared :3501 restore has a real admin and roster. */
import type { BrowserContext } from '@playwright/test';
import { execFileSync } from 'node:child_process';

export const APP_ORIGIN = 'http://127.0.0.1:3515';
const API = APP_ORIGIN;
const db = process.env.ERP_TEST_DB ?? '';
const anon = process.env.ERP_TEST_ANON ?? '';

function localValue(query: string): string {
  if (!/^x_erp_e2e_[a-z0-9]+$/.test(db)) throw new Error('Expected a disposable ERP database');
  return execFileSync('docker', ['exec', 'bj-approvals-finance-db-1', 'psql', '-X', '-v', 'ON_ERROR_STOP=1',
    '-U', 'supabase_admin', '-d', db, '-tAc', query], { encoding: 'utf8' }).trim();
}

export function localAdminName() {
  return localValue("select p.full_name from public.profiles p join public.user_roles r on r.user_id = p.id where r.role = 'admin' limit 1");
}

// Only the exact temporary account created by the current test. Never sweep other runs' 999… users.
export function temporaryEmployeeId(code: string, name: string) {
  if (!/^999[0-9]{7}$/.test(code) || !/^E2E [A-Za-z ]+ [0-9]+$/.test(name)) throw new Error('Unexpected ERP fixture');
  const id = localValue(`select id from public.profiles where employee_code = '${code}' and first_name = '${name}' and last_name = 'E2E'`);
  if (!/^[0-9a-f-]{36}$/.test(id)) throw new Error('ERP fixture employee not found');
  return id;
}

type Session = { access_token: string; [k: string]: unknown };
async function body(res: Response) {
  const text = await res.text();
  if (!res.ok) throw new Error(`${res.status} ${res.url.replace(API, '')}: ${text}`.slice(0, 500));
  return text ? JSON.parse(text) : null;
}
export async function adminSession(): Promise<Session> {
  if (process.env.E2E_BASE_URL !== APP_ORIGIN || process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY !== ''
    || !anon || !process.env.E2E_ADMIN_PASSWORD || process.env.E2E_ADMIN_CODE !== 'erpfixture') {
    throw new Error('Run ERP tests on the synthetic sandbox with global setup disabled');
  }
  const id = localValue("select p.id from profiles p join user_roles r on r.user_id=p.id where r.role='admin' and p.employee_code='erpfixture' and p.full_name='E2E Builder'");
  if (!id) throw new Error('Missing synthetic ERP builder');
  const session = await body(await fetch(API + '/auth/v1/token?grant_type=password', {
    method: 'POST',
    headers: { apikey: anon, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: 'erpfixture@bj-app.internal', password: process.env.E2E_ADMIN_PASSWORD }),
  }));
  if (session.user.id !== id) throw new Error('ERP sandbox and browser identities differ');
  return session;
}
export async function signInAsAdmin(ctx: BrowserContext, s: Session) {
  const value = 'base64-' + Buffer.from(JSON.stringify(s)).toString('base64url');
  const cookies: { name: string; value: string; url: string }[] = [];
  for (let i = 0; i * 3000 < value.length; i++) {
    cookies.push({ name: `bj-auth.${i}`, value: value.slice(i * 3000, (i + 1) * 3000), url: APP_ORIGIN });
  }
  await ctx.addCookies(cookies);
}
export function rpcAs(s: Session) {
  return async (name: string, args: Record<string, unknown> = {}) =>
    body(await fetch(`${API}/rest/v1/rpc/${name}`, {
      method: 'POST',
      headers: { apikey: anon, Authorization: `Bearer ${s.access_token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(args),
    }));
}
