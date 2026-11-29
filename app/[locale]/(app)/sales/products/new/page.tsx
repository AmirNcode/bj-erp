/** ERP › Sales (CEO feedback §5): add a product on its own page. Only people who manage Sales settings. */

export const dynamic = 'force-dynamic';

import { notFound } from 'next/navigation';
import { setRequestLocale } from 'next-intl/server';
import { loadSalesBootstrap } from '../../_components/load';
import { ProductEditor } from '../../_components/ProductEditor';

type Props = { params: Promise<{ locale: string }> };

export default async function SalesNewProductPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const boot = await loadSalesBootstrap();
  if (!boot.caps.settings) notFound();
  return <ProductEditor product={null} boot={boot} />;
}
