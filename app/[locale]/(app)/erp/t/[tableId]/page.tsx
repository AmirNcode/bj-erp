import { notFound } from 'next/navigation';
import { erpTable } from '@/lib/actions/erp';
import { TableView } from '../../_components/TableView';

export default async function ErpTablePage({ params }: { params: Promise<{ tableId: string }> }) {
  const { tableId } = await params;
  const r = await erpTable(tableId);
  if (!r.ok) notFound();
  return <TableView initialTable={r.data} />;
}
