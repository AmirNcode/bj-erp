import type { Metadata, Viewport } from 'next';
import localFont from 'next/font/local';
import { NextIntlClientProvider } from 'next-intl';
import { getMessages, setRequestLocale } from 'next-intl/server';
import { hasLocale } from 'next-intl';
import { notFound } from 'next/navigation';
import { Direction } from 'radix-ui';
import { routing } from '@/i18n/routing';
import { ServiceWorkerRegister } from '@/components/ServiceWorkerRegister';
import '../globals.css';

const vazirmatn = localFont({
  src: './../fonts/Vazirmatn[wght].woff2',
  variable: '--font-vazirmatn',
  weight: '100 900',
  display: 'swap',
});

const rubik = localFont({
  src: [
    { path: './../fonts/Rubik-VariableFont_wght.ttf', style: 'normal', weight: '300 900' },
    { path: './../fonts/Rubik-Italic-VariableFont_wght.ttf', style: 'italic', weight: '300 900' },
  ],
  variable: '--font-rubik',
  display: 'swap',
});

export const metadata: Metadata = {
  title: 'سامانه منابع انسانی',
  description: 'HR Management System',
};

export const viewport: Viewport = {
  themeColor: '#2E3C92',
  colorScheme: 'light',
  // Without `cover`, env(safe-area-inset-*) is 0 and the installed iPhone PWA's
  // bottom bar sits under the home indicator.
  viewportFit: 'cover',
};

export function generateStaticParams() {
  return routing.locales.map((locale) => ({ locale }));
}

type Props = {
  children: React.ReactNode;
  params: Promise<{ locale: string }>;
};

export default async function LocaleLayout({ children, params }: Props) {
  const { locale } = await params;

  if (!hasLocale(routing.locales, locale)) {
    notFound();
  }

  // Enable static rendering
  setRequestLocale(locale);

  // FR-94: the hidden ERP › Sales module's strings stay out of everyone's page; its own
  // layout (sales/layout.tsx, behind the permission) provides them.
  const messages = Object.fromEntries(Object.entries(await getMessages()).filter(([namespace]) => namespace !== 'sales' && namespace !== 'erp'));
  const dir = locale === 'fa' ? 'rtl' : 'ltr';

  return (
    <html
      lang={locale}
      dir={dir}
      className={`${rubik.variable} ${vazirmatn.variable} h-full antialiased font-sans`}
    >
      <body className="min-h-full flex flex-col">
        {/* Radix reads this provider, not <html dir>: roving-focus arrows and menu placement follow it. */}
        <Direction.Provider dir={dir}>
          <NextIntlClientProvider messages={messages}>
            {children}
          </NextIntlClientProvider>
        </Direction.Provider>
        <ServiceWorkerRegister />
      </body>
    </html>
  );
}
