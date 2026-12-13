/** Legacy archive links now open the unified Approvals page, whose guard preserves access. */
import { localeRedirect } from '@/lib/i18n/redirect';
export default async function RequestsReviewPage({ params, searchParams }: {
  params: Promise<{ locale: string }>;
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const { locale } = await params;
  const query = new URLSearchParams();
  for (const [key, value] of Object.entries(await searchParams)) {
    if (typeof value === 'string') query.set(key, value);
  }
  localeRedirect(`/manage/approvals${query.size ? `?${query}` : ''}`, locale);
}
