import { localeRedirect } from '@/lib/i18n/redirect';

export default async function LegacyRequestPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  localeRedirect('/request?form=daily-errand', locale);
}
