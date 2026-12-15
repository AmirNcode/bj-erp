/**
 * ERP tables engine (FR-102) — server guard and module shell.
 *
 * Without ERP access the bootstrap fails and this answers 404 (never a redirect that would confirm
 * the module exists). The `erp` strings reach the browser only from here (the root layout leaves
 * the namespace out). No header: each page draws its own.
 */

export const dynamic = 'force-dynamic';

import { localeRedirect } from '@/lib/i18n/redirect';
import { notFound } from 'next/navigation';
import { NextIntlClientProvider } from 'next-intl';
import { getMessages } from 'next-intl/server';
import { getCachedUser } from '@/lib/auth/context';
import { loadErpBootstrap } from './_components/load';
import { ErpBootstrapProvider } from './_components/ErpBootContext';
import { AutomationConfirmProvider } from './_components/AutomationConfirm';

type Props = { children: React.ReactNode; params: Promise<{ locale: string }> };

export default async function ErpLayout({ children, params }: Props) {
  const { locale } = await params;
  const user = await getCachedUser();
  if (!user) localeRedirect('/login', locale);
  const boot = await loadErpBootstrap();
  if (!boot) notFound();
  const messages = await getMessages();

  return (
    <NextIntlClientProvider messages={messages}>
      <ErpBootstrapProvider value={boot}>
        <AutomationConfirmProvider>{children}</AutomationConfirmProvider>
      </ErpBootstrapProvider>
    </NextIntlClientProvider>
  );
}
