// Disposable browser-test sandbox on http://127.0.0.1:3515. Only the schema and public
// reference lists come from :3501, plus this worktree's migrations that :3501 lacks.
// ERP history is append-only, so dispose of the entire test DB.
//
//   node scripts/erp-e2e.mjs                       ERP specs, synthetic builder only
//   node scripts/erp-e2e.mjs --demo <spec>...      demo org (scripts/seed-demo.mjs), named specs
//   node scripts/erp-e2e.mjs --demo --serve        demo org, stays up for a browser until stopped
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { randomBytes, createHmac } from 'node:crypto';
import { once } from 'node:events';
import { mkdtempSync, readFileSync, readdirSync, rmSync, lstatSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

const args = process.argv.slice(2);
const demo = args.includes('--demo');
const serve = args.includes('--serve');
const specs = args.filter(a => !a.startsWith('--'));
if (args.some(a => a.startsWith('--') && a !== '--demo' && a !== '--serve')
  || (demo ? serve === specs.length > 0 : args.length > 0)) {
  console.error('Usage: node scripts/erp-e2e.mjs [--demo (--serve | <spec>...)]');
  process.exit(2);
}
// These specs query a database directly, and it is not the demo one.
const demoSpecs = specs.map(s => s.replace(/^tests\/e2e\//, ''));
if (demo && demoSpecs.some(s =>
  !/^(?!erp-|view-as)[a-z0-9-]+\.spec\.ts$/.test(s))) {
  console.error('Use one or more exact demo spec filenames. ERP and view-as are excluded.');
  process.exit(2);
}

// Refuse shared checkouts, private settings and remote daemons before starting anything.
if (!lstatSync('.git').isFile() || readdirSync('.').some(f => /^\.env($|\.)/i.test(f) && f !== '.env.example')) {
  throw new Error('Use a dedicated linked worktree without environment files');
}
if (process.env.DOCKER_HOST || process.env.DOCKER_CONTEXT) throw new Error('Remove Docker overrides');
const socket = docker(['context', 'inspect', '--format', '{{.Endpoints.docker.Host}}']);
if (!socket.startsWith('unix:///')) throw new Error('Local Docker required');
process.env.DOCKER_HOST = socket;
const project = 'bj-approvals-finance';
const db = 'x_erp_e2e_' + randomBytes(8).toString('hex');
const host = '127.0.0.1';
const origin = 'http://' + host + ':3515';
// The demo org's published passwords (scripts/seed-demo.mjs) exist only in this sandbox.
const password = demo ? 'Admin!2026' : randomBytes(24).toString('hex');
const secret = randomBytes(32).toString('hex');
const encode = data => Buffer.from(JSON.stringify(data)).toString('base64url');
function sign(role) {
  const claims = encode({ alg: 'HS256', typ: 'JWT' }) + '.' +
    encode({ role, exp: Math.floor(Date.now() / 1000) + 4 * 3600 });
  return claims + '.' + createHmac('sha256', secret).update(claims).digest('base64url');
}
const anon = sign('anon');
const files = mkdtempSync(join(tmpdir(), db + '-'));
const appEnv = { HOME: process.env.HOME, PATH: process.env.PATH, TMPDIR: tmpdir(),
  DOCKER_HOST: socket, NEXT_TELEMETRY_DISABLED: '1', PLAYWRIGHT_BROWSERS_PATH: process.env.PLAYWRIGHT_BROWSERS_PATH, NEXT_PUBLIC_SUPABASE_URL: origin, SUPABASE_URL: origin,
  NEXT_PUBLIC_SUPABASE_ANON_KEY: anon, FILES_DIR: files };
const testEnv = demo
  // Named accounts win over a .env.test-accounts file, which holds local-roster logins.
  ? { ...appEnv, E2E_BASE_URL: origin, E2E_ADMIN_CODE: 'admin', E2E_ADMIN_PASSWORD: password,
    E2E_MANAGER_CODE: '1001', E2E_MANAGER_PASSWORD: 'Demo!2026' }
  : { ...appEnv, E2E_BASE_URL: origin, ERP_TEST_DB: db, ERP_TEST_ANON: anon,
    E2E_ADMIN_CODE: 'erpfixture', E2E_ADMIN_PASSWORD: password, NEXT_PUBLIC_SUPABASE_ANON_KEY: '' };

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
  const applied = new Set(docker(['exec', container, ...psql, 'postgres', '-tAc',
    'select filename from bj_deploy.schema_migrations']).split('\n'));
  const migrations = readdirSync('supabase/migrations').filter(f => f.endsWith('.sql')).sort();
  for (const file of migrations.filter(f => !applied.has(f))) {
    docker(['exec', '-i', container, ...psql, db, '-q', '--single-transaction', '-f', '-'],
      { input: readFileSync('supabase/migrations/' + file, 'utf8') });
    console.log('Applied', file);
  }
  const ahead = [...applied].filter(f => f && !migrations.includes(f));
  if (ahead.length) console.warn('WARNING: :3501 has migrations this worktree lacks:', ahead.join(' '));
  const reference = docker(['exec', container, 'pg_dump', '-U', 'supabase_admin', '-d', 'postgres',
    '-a', '-t', 'auth.schema_migrations', '-t', 'public.iran_provinces', '-t', 'public.jalali_months']);
  const read = file => readFileSync(file, 'utf8');
  const admin = read('deploy/sql/bootstrap_admin.sql');
  const builder = demo ? admin : admin
    .replace('admin@bj-app.internal', 'erpfixture@bj-app.internal')
    .replace('employee_code, full_name)', 'employee_code, full_name, must_change_password)')
    .replace("'admin', 'مدیر سیستم'", "'erpfixture', 'E2E Builder', false");
  docker(['exec', '-i', '-e', 'BJ_ADMIN_PASSWORD', container, ...psql, db], {
    env: { ...process.env, BJ_ADMIN_PASSWORD: password },
    input: [reference, read('supabase/seed.sql'), read('deploy/lib/sync-view-as-hook.sql'), builder].join('\n'),
  });
}

// Direct manager, department manager, then HR, in order. A migrated company has these steps, but
// seed.sql creates none, and without them one signature approves everything.
const demoChain = `
select set_config('request.jwt.claims', json_build_object('sub', id, 'role', 'authenticated')::text, true)
  from public.profiles where employee_code = 'admin';
insert into public.approval_steps (company_id, role, manager_scope, step_order)
select company_id, v.role::public.app_role, v.scope, v.step
  from public.profiles, (values ('manager', 'direct', 1), ('manager', 'department', 2), ('hr', 'direct', 3)) v(role, scope, step)
 where employee_code = 'admin';
update public.work_settings set approval_order_enforced = true;
`;

// Reuse the pinned service images and their local DB connections. Pass credentials
// by environment only. Both services use a new signing key and the scratch DB.
const label = 'bj.verify=' + randomBytes(16).toString('hex');
let serviceAttempted = false;
function service(name, binding) {
  const { Config } = JSON.parse(docker(['inspect', project + '-' + name + '-1']))[0];
  const env = {};
  for (const pair of Config.Env) {
    const key = pair.slice(0, pair.indexOf('='));
    if (/^(GOTRUE|PGRST)_/.test(key)) env[key] = key.endsWith('JWT_SECRET') ? secret : pair.slice(key.length + 1);
  }
  const key = name === 'auth' ? 'GOTRUE_DB_DATABASE_URL' : 'PGRST_DB_URI';
  const uri = new URL(env[key]);
  if (!['postgres:', 'postgresql:'].includes(uri.protocol) || uri.hostname !== 'db' ||
      (uri.port && uri.port !== '5432') || uri.pathname !== '/postgres' || uri.search || uri.hash) {
    throw new Error('Expected a plain local Docker DB URL without overrides');
  }
  uri.pathname = '/' + db;
  env[key] = uri.href;
  if (name === 'auth') Object.assign(env, { GOTRUE_SITE_URL: origin, API_EXTERNAL_URL: origin, GOTRUE_URI_ALLOW_LIST: origin });
  // Named after the scratch DB, so cleanup finds it even if this call is cut short.
  serviceAttempted = true;
  const id = docker(['create', '--pull=never', '--label', label, '--name', db + '-' + name, '--network', project + '_default', '-p', host + ':' + binding,
    ...Object.keys(env).flatMap(k => ['-e', k]), Config.Image], { env: { ...process.env, ...env } });
  if (!/^[0-9a-f]{64}$/.test(id)) throw new Error('Unexpected service ID');
  docker(['start', id]);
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

let build;
let app;
let tests;
let created = false;
let ready = false;
// Before READY a stop is a failure: the exit code is what the start-up checks look at.
function interrupt() {
  process.exitCode = serve && ready ? 0 : 1;
  build?.kill();
  tests?.kill('SIGINT');
  app?.kill();
}
for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, interrupt);
try {
  // Take the port first: a second sandbox stops here, before it can overwrite the running one's build.
  gateway.listen(3515, host);
  await once(gateway, 'listening');
  build = spawn('node', ['node_modules/next/dist/bin/next', 'build'], { env: appEnv, stdio: 'inherit' });
  if ((await once(build, 'exit'))[0] !== 0 || process.exitCode) throw new Error('Build failed or stopped');
  console.log('Attempting', db);
  try {
    docker(['exec', container, ...psql, 'postgres', '-c', 'create database ' + db]);
  } catch {
    // A lost response is ambiguous. Never assume an existing database belongs to us.
    throw new Error('Creation unconfirmed. Verify ownership manually before any cleanup of ' + db);
  }
  created = true;
  console.log('Created', db);
  seed();
  service('auth', '3517:9999');
  service('rest', '3518:3000');
  app = spawn('node', ['node_modules/next/dist/bin/next', 'start', '-H', 'localhost', '-p', '3516'],
    { env: appEnv, stdio: 'inherit' });
  for (let i = 0; i < 60; i++) {
    if (app.exitCode !== null || app.signalCode || process.exitCode || i === 59) throw new Error('Sandbox did not start');
    if ((await fetch(origin + '/login')).ok && (await fetch(origin + '/auth/v1/health')).ok) break;
    await delay(500);
  }
  if (demo) {
    const seeding = spawn('node', ['scripts/seed-demo.mjs'],
      { env: { ...appEnv, SUPABASE_SERVICE_ROLE_KEY: sign('service_role') }, stdio: 'inherit' });
    if ((await once(seeding, 'exit'))[0] !== 0 || process.exitCode) throw new Error('Demo seed failed or stopped');
    docker(['exec', '-i', container, ...psql, db, '-q', '--single-transaction', '-f', '-'], { input: demoChain });
  }
  if (serve) {
    ready = true;
    console.log(`READY ${origin}/login  stop with: kill ${process.pid}`);
    if (app.exitCode === null && !app.signalCode) await once(app, 'exit');
    if (process.exitCode === undefined) throw new Error('The app stopped by itself');
  } else {
    tests = spawn('node', ['node_modules/@playwright/test/cli.js', 'test',
      ...(demo ? demoSpecs.map(s => '/' + s.replaceAll('.', '\\.') + '$') : ['tests/e2e/erp-.*\\.spec\\.ts$']), '--workers=1', '--retries=0'],
    { stdio: 'inherit', env: testEnv });
    const [status] = await once(tests, 'exit');
    if (status !== 0) process.exitCode = 1;
    if (!demo) {
      const cleanup = spawn('npm', ['run', 'cleanup:e2e'],
        { env: { ...testEnv, NEXT_PUBLIC_SUPABASE_ANON_KEY: anon }, stdio: 'inherit' });
      if ((await once(cleanup, 'exit'))[0] !== 0) process.exitCode = 1;
    }
  }
} finally {
  app?.kill();
  gateway.close();
  if (serviceAttempted) {
    try {
      // Find even a Created container whose ID was lost before the CLI returned.
      const ids = docker(['ps', '-aq', '--no-trunc', '--filter', 'label=' + label,
        '--filter', 'name=^/' + db + '-(auth|rest)$']);
      for (const id of ids.split('\n').filter(Boolean)) {
        if (!/^[0-9a-f]{64}$/.test(id) || spawnSync('docker', ['rm', '-fv', id]).status !== 0) {
          throw new Error('Could not remove service');
        }
      }
    } catch {
      console.error('Check services for', db, label);
      process.exitCode = 1;
    }
  }
  rmSync(files, { recursive: true, force: true });
  // FORCE: an interrupted restore can still be connected.
  if (created) {
    docker(['exec', container, ...psql, 'postgres', '-c', `drop database ${db} with (force)`]);
    console.log('Dropped', db);
  }
}
