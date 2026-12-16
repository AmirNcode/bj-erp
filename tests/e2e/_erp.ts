/** ERP browser tests. Use the same local stack for DB lookups, auth, RPCs and the browser. */
import type { BrowserContext } from '@playwright/test';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { createClient } from '@supabase/supabase-js';

const ENV_FILE = process.env.ERP_ENV_FILE ?? '/Users/amir/Workspace/bj/.bj-deploy/erp-tables/.env';
const env: Record<string, string> = {};
for (const line of readFileSync(ENV_FILE, 'utf8').split('\n')) {
  const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
  if (m) env[m[1]] = m[2].replace(/^["']|["']$/g, '');
}
export const APP_ORIGIN = env.APP_ORIGIN;
const API = (process.env.ERP_BASE_URL ?? 'http://127.0.0.1:3502').replace(/\/$/, '');
const db = new URL(API).port === '3501' ? 'postgres' : 'erp';
const api = new URL(API);
const origin = new URL(APP_ORIGIN);
if ((!['127.0.0.1', 'localhost'].includes(api.hostname) && api.hostname !== origin.hostname)
  || api.port !== origin.port || !['3501', '3502'].includes(api.port)) {
  throw new Error('ERP_BASE_URL must point at the local :3501 or :3502 stack matching ERP_ENV_FILE');
}

function localValue(query: string): string {
  return execFileSync('docker', ['exec', 'bj-approvals-finance-db-1', 'psql', '-U', 'supabase_admin', '-d', db,
    '-tAc', query], { encoding: 'utf8' }).trim();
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

export async function removeTemporaryEmployee(code: string, name: string) {
  const id = temporaryEmployeeId(code, name);
  const client = createClient(API, env.SERVICE_ROLE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
  const { error } = await client.auth.admin.deleteUser(id);
  if (error) throw error;
}

type Session = { access_token: string; [k: string]: unknown };
async function body(res: Response) {
  const text = await res.text();
  if (!res.ok) throw new Error(`${res.status} ${res.url.replace(API, '')}: ${text}`.slice(0, 500));
  return text ? JSON.parse(text) : null;
}
export async function adminSession(): Promise<Session> {
  if (process.env.E2E_BASE_URL?.replace(/\/$/, '') !== origin.origin || process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY) {
    throw new Error('Set E2E_BASE_URL to APP_ORIGIN and NEXT_PUBLIC_SUPABASE_ANON_KEY to an empty string');
  }
  const email = localValue("select u.email from auth.users u join public.user_roles r on r.user_id = u.id where r.role = 'admin' limit 1");
  const link = await body(await fetch(`${API}/auth/v1/admin/generate_link`, {
    method: 'POST',
    headers: { apikey: env.SERVICE_ROLE_KEY, Authorization: `Bearer ${env.SERVICE_ROLE_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ type: 'magiclink', email }),
  }));
  return body(await fetch(`${API}/auth/v1/verify`, {
    method: 'POST',
    headers: { apikey: env.ANON_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ type: 'magiclink', token_hash: link.hashed_token ?? link.properties?.hashed_token }),
  }));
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
      headers: { apikey: env.ANON_KEY, Authorization: `Bearer ${s.access_token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(args),
    }));
}
