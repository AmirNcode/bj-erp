import { notFound } from 'next/navigation';
import { erpTable } from '@/lib/actions/erp';
import { ModuleForms } from '../../../_components/forms/ModuleForms';

export default async function Page({ params }: { params: Promise<{ tableId: string }> }) {
  const { tableId } = await params;
  const r = await erpTable(tableId);
  if (!r.ok) notFound();
  return <ModuleForms tableId={tableId} />;
}
