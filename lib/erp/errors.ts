// Parses a PostgREST error from an app_erp_* function (spec §9). Branches on the message prefix and
// SQLSTATE only: the HTTP status is not meaningful (P0002 arrives as 500; conflicts use PT409 = HTTP 409, because PostgREST retries 40001 forever).
import type { ErpError } from '@/lib/erp/types';

type RpcError = { message?: string; code?: string; details?: string | null };

function codeOf(e: RpcError): ErpError['code'] {
  const m = e.message ?? '';
  if (e.code === '25006') return 'read_only';
  if (m.startsWith('erp: not found')) return 'not_found';
  if (m.startsWith('erp: forbidden')) return 'forbidden';
  if (m.startsWith('erp: invalid input')) return 'invalid';
  if (m.startsWith('erp: conflict')) return 'conflict';
  return 'unknown';
}

export function parseErpError(e: RpcError): ErpError {
  const out: ErpError = { code: codeOf(e) };
  if (out.code === 'unknown' || out.code === 'read_only' || !e.details) return out;
  let d: unknown;
  try {
    d = JSON.parse(e.details);
  } catch {
    return out;
  }
  if (!d || typeof d !== 'object') return out;
  const x = d as Record<string, unknown>;
  if (typeof x.reason === 'string') out.reason = x.reason as ErpError['reason'];
  if (typeof x.field_id === 'string') out.field_id = x.field_id;
  if (typeof x.count === 'number') out.count = x.count;
  if (typeof x.max === 'number') out.max = x.max;
  if (Array.isArray(x.names)) out.names = x.names.map(String);
  for (const k of ['new_row', 'clash_field_id', 'clash_name_fa', 'clash_name_en'] as const) {
    if (typeof x[k] === 'string') out[k] = x[k] as string;
  }
  if (Array.isArray(x.conflicts)) out.conflicts = x.conflicts as ErpError['conflicts'];
  return out;
}
