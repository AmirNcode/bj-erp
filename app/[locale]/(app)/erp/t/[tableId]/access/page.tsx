import { notFound } from 'next/navigation';
import { erpTable } from '@/lib/actions/erp';
import { TableAccess } from '../../../_components/build/TableAccess';

export default async function Page({ params }: { params: Promise<{ tableId: string }> }) {
  const { tableId } = await params;
  const r = await erpTable(tableId);
  if (!r.ok || !r.data.build) notFound();
  return <TableAccess table={r.data} />;
}
