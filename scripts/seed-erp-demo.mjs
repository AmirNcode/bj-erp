// =============================================================================
// scripts/seed-erp-demo.mjs — demo data for the ERP tables engine (FR-102).
//
// Local stack only (refuses any other host). Signs in as the admin WITHOUT a password: asks the
// local GoTrue (service role key from the stack's .env) for a magic-link token and verifies it,
// then calls only rpc('app_erp_*') with that session. Idempotent: every id and client_op is a
// deterministic uuid, presence is checked first, and only real creations are counted.
//
//   ERP_BASE_URL   default http://127.0.0.1:3502
//   ERP_ENV_FILE   default /Users/amir/Workspace/bj/.bj-deploy/erp-tables/.env
//   ERP_ADMIN_EMAIL  optional; otherwise looked up in the local db container
// Run: npm run seed:erp
// =============================================================================

import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';

const ENV_FILE = process.env.ERP_ENV_FILE ?? '/Users/amir/Workspace/bj/.bj-deploy/erp-tables/.env';
const BASE = (process.env.ERP_BASE_URL ?? 'http://127.0.0.1:3502').replace(/\/$/, '');

function readEnv(path) {
  const out = {};
  for (const line of readFileSync(path, 'utf8').split('\n')) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
    if (m) out[m[1]] = m[2].replace(/^["']|["']$/g, '');
  }
  return out;
}

const env = readEnv(ENV_FILE);
const originHost = (() => { try { return new URL(env.APP_ORIGIN).hostname; } catch { return null; } })();
const host = new URL(BASE).hostname;
if (!['127.0.0.1', 'localhost'].includes(host) && host !== originHost) {
  console.error(`seed-erp-demo: refusing host ${host} (local stack only)`);
  process.exit(1);
}
if (!env.ANON_KEY || !env.SERVICE_ROLE_KEY) {
  console.error('seed-erp-demo: ANON_KEY / SERVICE_ROLE_KEY missing in ' + ENV_FILE);
  process.exit(1);
}

function adminEmail() {
  if (process.env.ERP_ADMIN_EMAIL) return process.env.ERP_ADMIN_EMAIL;
  const out = execFileSync('docker', ['exec', 'bj-approvals-finance-db-1', 'psql', '-U', 'supabase_admin', '-d', 'erp', '-tAc',
    "select u.email from auth.users u join public.user_roles r on r.user_id = u.id where r.role = 'admin' limit 1"],
  { encoding: 'utf8' }).trim();
  if (!out) throw new Error('no admin user found');
  return out;
}

async function json(res) {
  const text = await res.text();
  let body = null;
  try { body = text ? JSON.parse(text) : null; } catch { body = text; }
  if (!res.ok) throw new Error(`${res.status} ${res.url.replace(BASE, '')}: ${typeof body === 'string' ? body : JSON.stringify(body)}`.slice(0, 600));
  return body;
}

async function adminSession() {
  const link = await json(await fetch(`${BASE}/auth/v1/admin/generate_link`, {
    method: 'POST',
    headers: { apikey: env.SERVICE_ROLE_KEY, Authorization: `Bearer ${env.SERVICE_ROLE_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ type: 'magiclink', email: adminEmail() }),
  }));
  const hashed = link.hashed_token ?? link.properties?.hashed_token;
  return json(await fetch(`${BASE}/auth/v1/verify`, {
    method: 'POST',
    headers: { apikey: env.ANON_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ type: 'magiclink', token_hash: hashed }),
  }));
}

const session = await adminSession();

async function rpc(name, args = {}) {
  return json(await fetch(`${BASE}/rest/v1/rpc/${name}`, {
    method: 'POST',
    headers: { apikey: env.ANON_KEY, Authorization: `Bearer ${session.access_token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(args),
  }));
}

// ---- deterministic ids ---------------------------------------------------------------------
function uid(kind, key) {
  const b = createHash('sha1').update(`erp-seed:${kind}:${key}`).digest().subarray(0, 16);
  b[6] = (b[6] & 0x0f) | 0x50;
  b[8] = (b[8] & 0x3f) | 0x80;
  const h = b.toString('hex');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}
const op = (key) => uid('op', key);

function rng(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

let created = 0;

// ---- presence ------------------------------------------------------------------------------
const boot = await rpc('app_erp_bootstrap');
const haveModule = new Set(boot.modules.map((m) => m.id));
const haveTable = new Set(boot.tables.map((t) => t.id));
const haveCurrency = new Set(boot.currencies.map((c) => c.id));

// ---- module + currencies -------------------------------------------------------------------
const MODULE = uid('module', 'sales');
if (!haveModule.has(MODULE)) {
  await rpc('app_erp_save_module', { p: { id: MODULE, name_fa: 'فروش', name_en: 'Sales', client_op: op('module:sales') } });
  created++;
}

const CURRENCIES = [
  { key: 'irr', iso_code: 'IRR', name_fa: 'ریال', name_en: 'Rial', decimals: 0, general_rate: '1' },
  { key: 'eur-free', iso_code: 'EUR', name_fa: 'یورو — بازار آزاد', name_en: 'EUR — free market', symbol: '€', decimals: 2, general_rate: '1050000' },
  { key: 'eur-agreed', iso_code: 'EUR', name_fa: 'یورو — توافقی', name_en: 'EUR — agreed', symbol: '€', decimals: 2 },
];
const cur = {};
for (const c of CURRENCIES) {
  const id = uid('currency', c.key);
  cur[c.key] = id;
  if (haveCurrency.has(id)) continue;
  const { key, ...rest } = c;
  await rpc('app_erp_save_currency', { p: { id, client_op: op(`currency:${key}`), ...rest } });
  created++;
}

// ---- tables + fields -----------------------------------------------------------------------
const opt = (id, fa, en, color = 'gray') => ({ id, name_fa: fa, name_en: en, color, active: true });

const CITY = [opt('tehran', 'تهران', 'Tehran', 'blue'), opt('isfahan', 'اصفهان', 'Isfahan', 'green'), opt('shiraz', 'شیراز', 'Shiraz', 'orange'),
  opt('tabriz', 'تبریز', 'Tabriz', 'purple'), opt('mashhad', 'مشهد', 'Mashhad', 'yellow'), opt('ahvaz', 'اهواز', 'Ahvaz', 'red'),
  opt('karaj', 'کرج', 'Karaj'), opt('qom', 'قم', 'Qom', 'blue')];
const CKIND = [opt('contractor', 'پیمانکار', 'Contractor', 'blue'), opt('private', 'خصوصی', 'Private', 'green'),
  opt('government', 'دولتی', 'Government', 'orange'), opt('consultant', 'مشاور', 'Consultant', 'purple')];
const UNIT = [opt('piece', 'عدد', 'Piece'), opt('set', 'دست', 'Set', 'blue'), opt('meter', 'متر', 'Meter', 'green'), opt('kg', 'کیلوگرم', 'Kg', 'orange')];
const STAGE = [opt('inquiry', 'استعلام', 'Inquiry', 'gray'), opt('technical', 'پیشنهاد فنی', 'Technical proposal', 'blue'),
  opt('submitted', 'ارسال شده', 'Submitted', 'yellow'), opt('won', 'برنده', 'Won', 'green'), opt('lost', 'بازنده', 'Lost', 'red')];
const RKIND = [opt('bid', 'مناقصه', 'Bid', 'blue'), opt('contract', 'قرارداد', 'Contract', 'green')];
const TAGS = [opt('urgent', 'فوری', 'Urgent', 'red'), opt('export', 'صادرات', 'Export', 'blue'), opt('valve', 'شیرآلات', 'Valves', 'green'),
  opt('pump', 'پمپ', 'Pumps', 'orange'), opt('repeat', 'مشتری قدیمی', 'Repeat customer', 'purple')];

const TITLE = [opt('purchasing', 'خرید', 'Purchasing', 'blue'), opt('engineering', 'مهندسی', 'Engineering', 'green'), opt('management', 'مدیریت', 'Management', 'orange')];

const TABLES = {
  customers: {
    fa: 'مشتریان', en: 'Customers',
    fields: [
      { key: 'city', type: 'single_select', fa: 'شهر', en: 'City', config: { options: CITY } },
      { key: 'kind', type: 'single_select', fa: 'نوع', en: 'Kind', config: { options: CKIND } },
      { key: 'contact', type: 'text', fa: 'شخص تماس', en: 'Contact person' },
      { key: 'active', type: 'checkbox', fa: 'فعال', en: 'Active' },
      { key: 'website', type: 'url', fa: 'وب‌سایت', en: 'Website' },
      { key: 'priority', type: 'rating', fa: 'اولویت', en: 'Priority' },
    ],
  },
  products: {
    fa: 'محصولات', en: 'Products',
    fields: [
      { key: 'code', type: 'text', fa: 'کد', en: 'Code' },
      { key: 'unit', type: 'single_select', fa: 'واحد', en: 'Unit', config: { options: UNIT } },
      { key: 'currency', type: 'currency', fa: 'ارز', en: 'Currency' },
      { key: 'price', type: 'money', fa: 'قیمت فهرست', en: 'List price', config: { decimals: 2, show_rial: true, currencyKey: 'currency' } },
      { key: 'notes', type: 'long_text', fa: 'توضیحات', en: 'Notes' },
    ],
  },
  records: {
    fa: 'سوابق', en: 'Records',
    fields: [
      { key: 'no', type: 'auto_number', fa: 'شماره سابقه', en: 'Record no' },
      { key: 'stage', type: 'single_select', fa: 'مرحله', en: 'Stage', config: { options: STAGE } },
      { key: 'kind', type: 'single_select', fa: 'نوع', en: 'Kind', config: { options: RKIND } },
      { key: 'received', type: 'date', fa: 'تاریخ دریافت', en: 'Received date' },
      { key: 'deadline', type: 'date', fa: 'مهلت', en: 'Deadline' },
      { key: 'owner', type: 'person', fa: 'مسئول', en: 'Owner' },
      { key: 'currency', type: 'currency', fa: 'ارز', en: 'Currency' },
      { key: 'total', type: 'money', fa: 'قیمت کل ما', en: 'Our total price', config: { decimals: 2, show_rial: true, currencyKey: 'currency' } },
      { key: 'tags', type: 'multi_select', fa: 'برچسب‌ها', en: 'Tags', config: { options: TAGS } },
      { key: 'notes', type: 'long_text', fa: 'توضیحات', en: 'Notes' },
      { key: 'discount', type: 'percent', fa: 'تخفیف', en: 'Discount', config: { decimals: 1 } },
      { key: 'in-charge', type: 'person', fa: 'مسئولان پیگیری', en: 'In charge', config: { multiple: true, assign: true } },
    ],
  },
  contacts: {
    fa: 'مخاطبان', en: 'Contacts',
    fields: [
      { key: 'mobile', type: 'text', fa: 'موبایل', en: 'Mobile' },
      { key: 'title', type: 'single_select', fa: 'سمت', en: 'Title', config: { options: TITLE } },
      { key: 'email', type: 'email', fa: 'ایمیل', en: 'Email' },
      { key: 'phone', type: 'phone', fa: 'تلفن', en: 'Phone' },
    ],
  },
  items: {
    fa: 'اقلام پیشنهاد', en: 'Sales items',
    fields: [
      { key: 'qty', type: 'number', fa: 'تعداد', en: 'Qty', config: { decimals: 0 } },
      { key: 'currency', type: 'currency', fa: 'ارز', en: 'Currency' },
      { key: 'price', type: 'money', fa: 'قیمت واحد', en: 'Unit price', config: { decimals: 2, show_rial: true, currencyKey: 'currency' } },
    ],
  },
};

const info = {}; // table key -> { id, primary, f: { key -> field id } }
for (const [tk, def] of Object.entries(TABLES)) {
  const id = uid('table', tk);
  if (!haveTable.has(id)) {
    await rpc('app_erp_save_table', { p: { id, module_id: MODULE, name_fa: def.fa, name_en: def.en, client_op: op(`table:${tk}`) } });
    created++;
  }
  const t = await rpc('app_erp_table', { p_table: id });
  const have = new Set(t.fields.map((f) => f.id));
  const f = {};
  for (const fd of def.fields) {
    const fid = uid('field', `${tk}:${fd.key}`);
    f[fd.key] = fid;
    if (have.has(fid)) continue;
    let config = fd.config;
    if (config?.currencyKey) {
      const { currencyKey, ...rest } = config;
      config = { ...rest, currency_field_id: f[currencyKey] };
    }
    await rpc('app_erp_save_field', { p: { id: fid, table_id: id, type: fd.type, name_fa: fd.fa, name_en: fd.en, ...(config ? { config } : {}), client_op: op(`field:${tk}:${fd.key}`) } });
    created++;
  }
  info[tk] = { id, primary: t.primary_field_id, f };
}

// ---- rows ----------------------------------------------------------------------------------
async function existingRows(tableId) {
  const ids = new Set();
  for (let offset = 0; ; offset += 100) {
    const page = await rpc('app_erp_rows', { p_table: tableId, p_query: { sort: [], filter: { mode: 'and', conds: [] }, search: '', offset, limit: 100 } });
    for (const r of page.rows) ids.add(r.id);
    if (offset + 100 >= page.total) break;
  }
  return ids;
}

const people = (await rpc('app_erp_people', { p_search: '', p_limit: 20 })).filter((p) => p.active !== false).map((p) => p.id);
const pick = (r, arr) => arr[Math.floor(r() * arr.length)];
const isoDay = (offset) => new Date(Date.UTC(2026, 0, 1) + offset * 86400000).toISOString().slice(0, 10);
const CURKEYS = ['irr', 'eur-free', 'eur-agreed'];
const currencyCell = (r) => {
  const k = pick(r, CURKEYS);
  return { key: k, cell: { c: cur[k], r: k === 'eur-agreed' ? 1_000_000 + Math.floor(r() * 100_000) : null } };
};
const WORDS = ['Alborz', 'Pars', 'Sepahan', 'Zagros', 'Kavir', 'Arvand', 'Damavand', 'Sahand', 'Hirkan', 'Tous'];
const THINGS = ['Gate valve', 'Ball valve', 'Centrifugal pump', 'Check valve', 'Strainer', 'Actuator', 'Flange set', 'Gasket kit'];

async function seedRows(tk, count, build) {
  const t = info[tk];
  const have = await existingRows(t.id);
  for (let i = 0; i < count; i++) {
    const id = uid('row', `${tk}:${i}`);
    if (have.has(id)) continue;
    const r = rng(i + 1 + tk.length * 1000);
    const cells = build(i, r, t.f);
    await rpc('app_erp_create_row', { p_table: t.id, p_id: id, p_cells: cells, p_client_op: op(`row:${tk}:${i}`) });
    created++;
  }
}

await seedRows('customers', 40, (i, r, f) => {
  const c = {
    [info.customers.primary]: `${pick(r, WORDS)} ${pick(r, ['Industries', 'Engineering', 'Petrochemical', 'Steel', 'Energy'])} ${String(i + 1).padStart(2, '0')}`,
    [f.city]: pick(r, CITY).id,
    [f.kind]: pick(r, CKIND).id,
    [f.contact]: `${pick(r, ['Ali', 'Sara', 'Reza', 'Maryam', 'Hassan', 'Neda'])} ${pick(r, ['Ahmadi', 'Karimi', 'Rezaei', 'Hosseini'])}`,
  };
  if (r() < 0.7) c[f.active] = true;
  return c;
});

await seedRows('products', 30, (i, r, f) => {
  const { cell } = currencyCell(r);
  const c = {
    [info.products.primary]: `${pick(r, THINGS)} DN${pick(r, [25, 40, 50, 80, 100, 150])} #${i + 1}`,
    [f.code]: `P-${String(1000 + i)}`,
    [f.unit]: pick(r, UNIT).id,
    [f.currency]: cell,
    [f.price]: Math.round((50 + r() * 9950) * 100) / 100,
  };
  if (r() < 0.5) c[f.notes] = `Seed product ${i + 1}.\nSecond line of notes.`;
  return c;
});

await seedRows('records', 200, (i, r, f) => {
  const { cell } = currencyCell(r);
  const received = Math.floor(r() * 300);
  const c = {
    [info.records.primary]: `${pick(r, WORDS)} ${pick(r, ['pipeline', 'refinery', 'plant', 'terminal', 'unit'])} ${i + 1}`,
    [f.stage]: pick(r, STAGE).id,
    [f.kind]: pick(r, RKIND).id,
    [f.received]: isoDay(received),
    [f.deadline]: isoDay(received + 10 + Math.floor(r() * 60)),
    [f.currency]: cell,
    [f.total]: Math.round((1000 + r() * 499000) * 100) / 100,
  };
  if (people.length && r() < 0.8) c[f.owner] = pick(r, people);
  const nTags = Math.floor(r() * 3);
  if (nTags) c[f.tags] = [...new Set(Array.from({ length: nTags }, () => pick(r, TAGS).id))];
  if (r() < 0.3) c[f.notes] = `Note for record ${i + 1}.`;
  return c;
});

// ---- links, lookup, rollups (FR-102 b) --------------------------------------------------------
async function ensureField(tableKey, fid, p) {
  const t = await rpc('app_erp_table', { p_table: info[tableKey].id });
  if (t.fields.some((f) => f.id === fid)) return;
  await rpc('app_erp_save_field', { p: { id: fid, table_id: info[tableKey].id, client_op: op(`field:${tableKey}:${fid}`), ...p } });
  created++;
}
const L = {
  customer: uid('field', 'records:customer'), customerRev: uid('field', 'customers:records'),
  products: uid('field', 'records:products'), productsRev: uid('field', 'products:records'),
  city: uid('field', 'records:customer-city'), count: uid('field', 'customers:records-count'), won: uid('field', 'customers:won-total'),
};
await ensureField('records', L.customer, { reverse_id: L.customerRev, type: 'link', name_fa: 'مشتری', name_en: 'Customer',
  config: { target_table_id: info.customers.id, multiple: false } });
await ensureField('records', L.products, { reverse_id: L.productsRev, type: 'link', name_fa: 'محصولات', name_en: 'Products',
  config: { target_table_id: info.products.id, multiple: true } });
await ensureField('records', L.city, { type: 'lookup', name_fa: 'شهر مشتری', name_en: 'Customer city',
  config: { link_field_id: L.customer, target_field_id: info.customers.f.city } });
await ensureField('customers', L.count, { type: 'rollup', name_fa: 'تعداد سوابق', name_en: 'Records count',
  config: { link_field_id: L.customerRev, fn: 'count' } });
await ensureField('customers', L.won, { type: 'rollup', name_fa: 'جمع سوابق برنده', name_en: 'Won total',
  config: { link_field_id: L.customerRev, fn: 'sum', target_field_id: info.records.f.total,
    condition: { mode: 'and', conds: [{ field: info.records.f.stage, op: 'any_of', value: ['won'] }] } } });

{
  const rt = await rpc('app_erp_table', { p_table: info.records.id });
  const recordIndex = new Map(Array.from({ length: 200 }, (_, i) => [uid('row', `records:${i}`), i]));
  const customerIds = Array.from({ length: 40 }, (_, i) => uid('row', `customers:${i}`));
  const productIds = Array.from({ length: 30 }, (_, i) => uid('row', `products:${i}`));
  for (let offset = 0; ; offset += 100) {
    const page = await rpc('app_erp_rows', { p_table: info.records.id, p_query: { sort: [], filter: { mode: 'and', conds: [] }, search: '', offset, limit: 100 } });
    for (const row of page.rows) {
      const n = recordIndex.get(row.id);
      if (n === undefined) continue;
      const r = rng(n + 7000);
      const want = {
        [L.customer]: [customerIds[n % 35]],
        [L.products]: [...new Set(Array.from({ length: 1 + Math.floor(r() * 3) }, () => productIds[Math.floor(r() * 30)]))],
      };
      const cells = {};
      for (const [fid, ids] of Object.entries(want)) {
        const cur = (row.computed?.[fid]?.rows ?? []).map((x) => x.id);
        if (cur.length === ids.length && ids.every((x) => cur.includes(x))) continue;
        cells[fid] = ids;
      }
      if (!Object.keys(cells).length) continue;
      await rpc('app_erp_save_row', { p_row: row.id, p_base_version: row.version, p_schema_version: rt.schema_version,
        p_cells: cells, p_client_op: op(`links:${n}:v${row.version}`) });
      created++;
    }
    if (offset + 100 >= page.total) break;
  }
}

// ---- formulas (FR-102 c) ------------------------------------------------------------------------------
{
  const I = info.items.f;
  const F = {
    items: uid('field', 'records:items'), itemsRev: uid('field', 'items:records'),
    line: uid('field', 'items:line-total'), bid: uid('field', 'records:bid-total'),
    days: uid('field', 'records:days-left'), workdays: uid('field', 'records:workdays-left'),
  };
  await ensureField('records', F.items, { reverse_id: F.itemsRev, type: 'link', name_fa: 'اقلام', name_en: 'Items',
    config: { target_table_id: info.items.id, multiple: true } });
  await ensureField('items', F.line, { type: 'formula', name_fa: 'جمع ردیف', name_en: 'Line total',
    config: { ast: { op: '*', a: { f: I.qty }, b: { f: I.price } }, decimals: 2, show_rial: true } });
  await ensureField('records', F.bid, { type: 'rollup', name_fa: 'جمع پیشنهاد', name_en: 'Bid total',
    config: { link_field_id: F.items, fn: 'sum', target_field_id: F.line } });
  await ensureField('records', F.days, { type: 'formula', name_fa: 'روزهای مانده', name_en: 'Days left',
    config: { ast: { fn: 'DAYS', args: [{ f: info.records.f.deadline }] } } });
  await ensureField('records', F.workdays, { type: 'formula', name_fa: 'روزهای کاری مانده', name_en: 'Working days left',
    config: { ast: { fn: 'WORKDAYS', args: [{ f: info.records.f.deadline }] } } });

  const ITEMS = [
    { qty: 4, cur: 'eur-free', price: 125.5 }, { qty: 10, cur: 'eur-free', price: 32.25 },
    { qty: 2, cur: 'irr', price: 48_000_000 }, { qty: 6, cur: 'eur-free', price: 910 },
  ];
  await seedRows('items', ITEMS.length, (i, _r, f) => ({
    [info.items.primary]: `Item ${i + 1}`,
    [f.qty]: ITEMS[i].qty,
    [f.currency]: { c: cur[ITEMS[i].cur], r: null },
    [f.price]: ITEMS[i].price,
  }));

  // items 0-1 on the first record, 2-3 on the second
  const rt = await rpc('app_erp_table', { p_table: info.records.id });
  const itemId = (i) => uid('row', `items:${i}`);
  const WANT = [[uid('row', 'records:0'), [itemId(0), itemId(1)]], [uid('row', 'records:1'), [itemId(2), itemId(3)]]];
  for (const [rowId, ids] of WANT) {
    const row = (await rpc('app_erp_row', { p_row: rowId })).row;
    const have = (row.computed?.[F.items]?.rows ?? []).map((x) => x.id);
    if (ids.every((x) => have.includes(x))) continue;
    await rpc('app_erp_save_row', { p_row: rowId, p_base_version: row.version, p_schema_version: rt.schema_version,
      p_cells: { [F.items]: ids }, p_client_op: op(`items-link:${rowId}:v${row.version}`) });
    created++;
  }
}

// ---- forms (FR-102 g) -------------------------------------------------------------------------------
{
  const haveForms = new Set((await rpc('app_erp_forms', { p_table: info.records.id })).map((f) => f.id));
  const R = info.records.f;
  const item = (field_id, required = false) => ({ t: 'field', field_id, required });
  const FORMS = [
    { key: 'new-inquiry', kind: 'create', name_fa: 'ثبت استعلام جدید', name_en: 'New inquiry',
      intro_fa: 'اطلاعات استعلام را وارد کنید.', intro_en: 'Enter the inquiry details.',
      items: [item(info.records.primary, true), item(L.customer, true), item(R.stage), item(R.received), item(R.currency),
        item(R.total), item(R['in-charge']), item(L.city)] },
    { key: 'update-stage', kind: 'update', name_fa: 'به‌روزرسانی مرحله', name_en: 'Update stage',
      items: [item(R.stage, true), item(R.currency), item(R.total)] },
  ];
  for (const f of FORMS) {
    const id = uid('form', `records:${f.key}`);
    if (haveForms.has(id)) continue;
    const { key, ...rest } = f;
    await rpc('app_erp_save_form', { p: { id, table_id: info.records.id, client_op: op(`form:${key}`), ...rest } });
    created++;
  }
}

// ---- contacts + sub-form create forms (FR-102 g2) -----------------------------------------------------
{
  const C = info.contacts.f;
  const K = {
    current: uid('field', 'contacts:current-company'), currentRev: uid('field', 'customers:contact-people'),
    previous: uid('field', 'contacts:previous-company'), previousRev: uid('field', 'customers:former-contacts'),
  };
  await ensureField('contacts', K.current, { reverse_id: K.currentRev, type: 'link', name_fa: 'شرکت فعلی', name_en: 'Current company',
    config: { target_table_id: info.customers.id, multiple: false } });
  await ensureField('contacts', K.previous, { reverse_id: K.previousRev, type: 'link', name_fa: 'شرکت قبلی', name_en: 'Previous company',
    config: { target_table_id: info.customers.id, multiple: false } });
  // The reverse sides get their own names ("Contact person" / «شخص تماس» is already the demo text field).
  const RENAME = [[K.currentRev, 'اشخاص تماس', 'Contact people'], [K.previousRev, 'مخاطبان پیشین', 'Former contacts']];
  const ct = await rpc('app_erp_table', { p_table: info.customers.id });
  for (const [fid, fa, en] of RENAME) {
    const f = ct.fields.find((x) => x.id === fid);
    if (!f || (f.name_fa === fa && f.name_en === en)) continue;
    await rpc('app_erp_save_field', { p: { id: fid, table_id: info.customers.id, name_fa: fa, name_en: en, client_op: op(`rename:${fid}:${en}`) } });
    created++;
  }

  await seedRows('contacts', 2, (i, r, f) => ({
    [info.contacts.primary]: ['Reza Karimi', 'Sara Ahmadi'][i],
    [f.mobile]: ['09120000001', '09120000002'][i],
    [f.title]: ['purchasing', 'engineering'][i],
  }));
  {
    const rt = await rpc('app_erp_table', { p_table: info.contacts.id });
    const rowId = uid('row', 'contacts:0');
    const row = (await rpc('app_erp_row', { p_row: rowId })).row;
    const have = (row.computed?.[K.current]?.rows ?? []).map((x) => x.id);
    if (!have.includes(uid('row', 'customers:0'))) {
      await rpc('app_erp_save_row', { p_row: rowId, p_base_version: row.version, p_schema_version: rt.schema_version,
        p_cells: { [K.current]: [uid('row', 'customers:0')] }, p_client_op: op(`contact-company:${rowId}:v${row.version}`) });
      created++;
    }
  }

  const item = (field_id, required = false, extra = {}) => ({ t: 'field', field_id, required, ...extra });
  const contactForm = uid('form', 'contacts:new-contact');
  const haveC = new Set((await rpc('app_erp_forms', { p_table: info.contacts.id })).map((f) => f.id));
  if (!haveC.has(contactForm)) {
    await rpc('app_erp_save_form', { p: { id: contactForm, table_id: info.contacts.id, client_op: op('form:contacts:new-contact'), kind: 'create',
      name_fa: 'مخاطب جدید', name_en: 'New contact',
      items: [item(info.contacts.primary, true), item(C.mobile), item(C.title)] } });
    created++;
  }
  const haveK = new Set((await rpc('app_erp_forms', { p_table: info.customers.id })).map((f) => f.id));
  const customerForm = uid('form', 'customers:add-customer');
  if (!haveK.has(customerForm)) {
    await rpc('app_erp_save_form', { p: { id: customerForm, table_id: info.customers.id, client_op: op('form:customers:add-customer'), kind: 'create',
      name_fa: 'افزودن مشتری', name_en: 'Add customer',
      items: [item(info.customers.primary, true), item(info.customers.f.city), item(K.currentRev, false, { new_form: contactForm })] } });
    created++;
  }
}

// ---- demo values for the field types (FR-102 h) ------------------------------------------------------------
{
  const FILL = [
    ['customers', 0, { website: 'https://example.com', priority: 4 }],
    ['customers', 1, { website: 'https://example.org/products', priority: 2 }],
    ['customers', 2, { priority: 5 }],
    ['records', 0, { discount: 0.125 }],
    ['records', 1, { discount: 0.05 }],
    ['records', 2, { discount: 0.2 }],
    ['contacts', 0, { email: 'reza.karimi@example.com', phone: '+98 21 1234 5678' }],
    ['contacts', 1, { email: 'sara.ahmadi@example.com', phone: '0912 345 6789' }],
  ];
  for (const [tk, i, vals] of FILL) {
    const t = info[tk];
    const rowId = uid('row', `${tk}:${i}`);
    const row = (await rpc('app_erp_row', { p_row: rowId })).row;
    const cells = {};
    for (const [k, v] of Object.entries(vals)) if (row.cells?.[t.f[k]] === undefined) cells[t.f[k]] = v;
    if (!Object.keys(cells).length) continue;
    const rt = await rpc('app_erp_table', { p_table: t.id });
    await rpc('app_erp_save_row', { p_row: rowId, p_base_version: row.version, p_schema_version: rt.schema_version,
      p_cells: cells, p_client_op: op(`fill:${tk}:${i}:${Object.keys(vals).join(',')}:v${row.version}`) });
    created++;
  }
}

console.log(`created ${created}`);
