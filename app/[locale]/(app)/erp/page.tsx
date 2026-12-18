import { getCachedPermissions, getCachedUser } from '@/lib/auth/context';
import { can } from '@/lib/permissions/catalog';
import { erpWork } from '@/lib/actions/erp';
import { ErpHome } from './_components/ErpHome';

export default async function ErpPage() {
  const user = await getCachedUser();
  const perms = user ? await getCachedPermissions(user.id) : {};
  const work = await erpWork(0, 20);
  return <ErpHome hasSales={can(perms, 'sales', 'read')} work={work.ok ? work.data : null} />;
}
