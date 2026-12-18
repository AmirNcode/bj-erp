// Run with node scripts/erp-e2e.mjs. Only the schema and public reference lists
// come from :3501. ERP history is append-only, so dispose of the entire test DB.
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { randomBytes, createHmac } from 'node:crypto';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
import http from 'node:http';
import { setTimeout as delay } from 'node:timers/promises';

const project = 'bj-approvals-finance';
const db = 'x_erp_e2e_' + randomBytes(8).toString('hex');
const host = '127.0.0.1';
const origin = 'http://' + host + ':3515';
const password = randomBytes(24).toString('hex');
const secret = randomBytes(32).toString('hex');
const encode = data => Buffer.from(JSON.stringify(data)).toString('base64url');
const claims = encode({ alg: 'HS256', typ: 'JWT' }) + '.' +
  encode({ role: 'anon', exp: Math.floor(Date.now() / 1000) + 3600 });
const anon = claims + '.' + createHmac('sha256', secret).update(claims).digest('base64url');
const appEnv = { ...process.env, NEXT_PUBLIC_SUPABASE_URL: origin, SUPABASE_URL: origin,
  NEXT_PUBLIC_SUPABASE_ANON_KEY: anon };
const testEnv = { ...appEnv, E2E_BASE_URL: origin, ERP_TEST_DB: db, ERP_TEST_ANON: anon,
  E2E_ADMIN_CODE: 'erpfixture', E2E_ADMIN_PASSWORD: password };

function docker(args, options = {}) {
  return execFileSync('docker', args, { encoding: 'utf8', ...options }).trim();
}
const container = project + '-db-1';
const psql = ['psql', '-X', '-U', 'supabase_admin', '-v', 'ON_ERROR_STOP=1', '-d'];
function seed() {
  const dump = execFileSync('docker', ['exec', container, 'pg_dump', '-U', 'supabase_admin', '-d', 'postgres',
    '-s', '-Fc'], { maxBuffer: 16 * 1024 * 1024 });
  const restore = spawnSync('docker', ['exec', '-i', container, 'pg_restore', '-U', 'supabase_admin', '-d', db],
    { input: dump, encoding: 'utf8' });
  const errors = restore.stderr.split('\n').filter(l => l.startsWith('pg_restore: error:'));
  if (restore.status && (!errors.length || errors.some(l => !/cron|graphql|only create extension in database postgres/.test(l)))) {
    throw new Error('Unexpected ERP schema restore error: ' + errors.join('\n'));
  }
  const reference = docker(['exec', container, 'pg_dump', '-U', 'supabase_admin', '-d', 'postgres',
    '-a', '-t', 'auth.schema_migrations', '-t', 'public.iran_provinces', '-t', 'public.jalali_months']);
  const read = file => readFileSync(file, 'utf8');
  const builder = read('deploy/sql/bootstrap_admin.sql')
    .replace('admin@bj-app.internal', 'erpfixture@bj-app.internal')
    .replace('employee_code, full_name)', 'employee_code, full_name, must_change_password)')
    .replace("'admin', 'مدیر سیستم'", "'erpfixture', 'E2E Builder', false");
  docker(['exec', '-i', '-e', 'BJ_ADMIN_PASSWORD', container, ...psql, db], {
    env: { ...process.env, BJ_ADMIN_PASSWORD: password },
    input: [reference, read('supabase/seed.sql'), read('deploy/lib/sync-view-as-hook.sql'), builder].join('\n'),
  });
}

// Reuse the pinned service images and their local DB connections. Pass credentials
// by environment only. Both services use a new signing key and the scratch DB.
function service(name, binding) {
  const { Config } = JSON.parse(docker(['inspect', project + '-' + name + '-1']))[0];
  const env = {};
  for (const pair of Config.Env) {
    const key = pair.slice(0, pair.indexOf('='));
    if (/^(GOTRUE|PGRST)_/.test(key)) env[key] = key.endsWith('JWT_SECRET') ? secret : pair.slice(key.length + 1);
  }
  const key = name === 'auth' ? 'GOTRUE_DB_DATABASE_URL' : 'PGRST_DB_URI';
  const uri = new URL(env[key]);
  if (uri.hostname !== 'db' || uri.pathname !== '/postgres') throw new Error('Expected the local Docker DB');
  uri.pathname = '/' + db;
  env[key] = uri.href;
  if (name === 'auth') Object.assign(env, { GOTRUE_SITE_URL: origin, API_EXTERNAL_URL: origin, GOTRUE_URI_ALLOW_LIST: origin });
  return docker(['run', '--rm', '-d', '--network', project + '_default', '-p', host + ':' + binding,
    ...Object.keys(env).flatMap(k => ['-e', k]), Config.Image], { env: { ...process.env, ...env } });
}

// Same-origin routes as the local Caddy gateway. Never forward to the shared app.
const gateway = http.createServer((req, res) => {
  const route = req.url.match(/^\/(auth|rest)\/v1\//);
  const upstream = http.request({
    hostname: route ? host : 'localhost',
    port: route ? (route[1] === 'auth' ? 3517 : 3518) : 3516,
    path: route ? req.url.slice(route[0].length - 1) : req.url, method: req.method,
    headers: { ...req.headers, 'x-forwarded-proto': 'http', 'x-forwarded-host': req.headers.host },
  }, r => { res.writeHead(r.statusCode, r.headers); r.pipe(res); });
  upstream.on('error', () => { res.writeHead(502); res.end(); });
  req.pipe(upstream);
});

const services = [];
let app;
let tests;
function interrupt() { tests?.kill('SIGINT'); app?.kill(); process.exitCode = 1; }
process.on('SIGINT', interrupt);
process.on('SIGTERM', interrupt);
execFileSync('npm', ['run', 'build'], { env: appEnv, stdio: 'inherit' });
docker(['exec', container, ...psql, 'postgres', '-c', 'create database ' + db]);
console.log('Created', db);
try {
  seed();
  services.push(service('auth', '3517:9999'));
  services.push(service('rest', '3518:3000'));
  gateway.listen(3515, host);
  await once(gateway, 'listening');
  app = spawn('node', ['node_modules/next/dist/bin/next', 'start', '-H', 'localhost', '-p', '3516'],
    { env: appEnv, stdio: 'inherit' });
  for (let i = 0; i < 60; i++) {
    if (app.exitCode !== null || process.exitCode || i === 59) throw new Error('Sandbox did not start');
    if ((await fetch(origin + '/login')).ok && (await fetch(origin + '/auth/v1/health')).ok) break;
    await delay(500);
  }
  tests = spawn('node', ['node_modules/@playwright/test/cli.js', 'test', 'tests/e2e/erp-.*\\.spec\\.ts$', '--workers=1', '--retries=0'],
    { stdio: 'inherit', env: { ...testEnv, NEXT_PUBLIC_SUPABASE_ANON_KEY: '' } });
  const [status] = await once(tests, 'exit');
  if (status !== 0) process.exitCode = 1;
  const cleanup = spawn('npm', ['run', 'cleanup:e2e'], { env: testEnv, stdio: 'inherit' });
  if ((await once(cleanup, 'exit'))[0] !== 0) process.exitCode = 1;
} finally {
  app?.kill();
  gateway.close();
  for (const id of services) {
    if (spawnSync('docker', ['stop', id]).status !== 0) process.exitCode = 1;
  }
  docker(['exec', container, ...psql, 'postgres', '-c', 'drop database ' + db]);
  console.log('Dropped', db);
}
