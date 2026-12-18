import { TableShell } from '../../_components/shell/TableShell';

/** Table pages (Data, Forms, Automations, Access) share one frame; it stays mounted between them. */
export default async function TableLayout({ children, params }: { children: React.ReactNode; params: Promise<{ tableId: string }> }) {
  const { tableId } = await params;
  return <TableShell tableId={tableId} updatedAt={new Date().toISOString()}>{children}</TableShell>;
}
