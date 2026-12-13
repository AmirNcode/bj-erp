/** Old Account tab: language moved to Preferences, password + logout to Account security. */

export const dynamic = 'force-dynamic';

import { localeRedirect } from '@/lib/i18n/redirect';

type Props = {
  params: Promise<{ locale: string }>;
};

export default async function AccountRedirect({ params }: Props) {
  const { locale } = await params;
  localeRedirect('/profile/preferences', locale);
}
