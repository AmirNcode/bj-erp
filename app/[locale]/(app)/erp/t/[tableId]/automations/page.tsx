import { notFound } from 'next/navigation';
import { erpTable } from '@/lib/actions/erp';
import { ModuleAutomations } from '../../../_components/build/ModuleAutomations';

export default async function Page({ params }: { params: Promise<{ tableId: string }> }) {
  const { tableId } = await params;
  const r = await erpTable(tableId);
  if (!r.ok || !r.data.build) notFound();
  return <ModuleAutomations tableId={tableId} />;
}
