import { getCachedPermissions, getCachedUser } from '@/lib/auth/context';
import { can } from '@/lib/permissions/catalog';
import { ErpHome } from './_components/ErpHome';

export default async function ErpPage() {
  const user = await getCachedUser();
  const perms = user ? await getCachedPermissions(user.id) : {};
  return <ErpHome hasSales={can(perms, 'sales', 'read')} />;
}
