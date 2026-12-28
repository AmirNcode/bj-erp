import { createClient } from '@/lib/supabase/server';
import { isUuid } from '@/lib/files/store';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

/** On every answer, errors too: nothing here may stay in a cache or run as a page. */
const HEADERS = {
  'Cache-Control': 'private, no-store',
  'X-Content-Type-Options': 'nosniff',
  'Content-Security-Policy': "default-src 'none'",
};
const refuse = (status: number, error: string) => Response.json({ error }, { status, headers: HEADERS });

/** FR-106: one feedback screenshot. The database function answers the admin only; any refusal is a plain 404. */
export async function GET(_request: Request, context: { params: Promise<{ id: string; n: string }> }) {
  const { id, n } = await context.params;
  if (!isUuid(id) || !/^[1-3]$/.test(n)) return refuse(404, 'not found');

  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth?.user) return refuse(401, 'unauthorized');

  const { data, error } = await supabase.rpc('app_admin_feedback_image', { p_id: id, p_position: Number(n) });
  if (error || !data) return refuse(404, 'not found');
  const jpeg = new Uint8Array(Buffer.from(data, 'base64'));
  return new Response(jpeg, {
    headers: { ...HEADERS, 'Content-Type': 'image/jpeg', 'Content-Length': String(jpeg.length) },
  });
}
