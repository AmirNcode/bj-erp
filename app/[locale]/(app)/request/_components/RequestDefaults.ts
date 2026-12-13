import { createContext } from 'react';
import type { getMyBalance } from '@/lib/actions/leave/balances';

export type InitialBalance = {
  typeId: string;
  result: Awaited<ReturnType<typeof getMyBalance>>;
};

// Keep initial reads above the keyed form. A tab change must only reset editable state.
export const RequestDefaults = createContext<{
  saved: string | null | undefined;
  initialBalance: InitialBalance | null;
} | null>(null);
