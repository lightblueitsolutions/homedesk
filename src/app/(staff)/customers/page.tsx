import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { CustomerDirectory } from "@/modules/customers/components/CustomerDirectory";
import {
  createSupabaseCustomersRepository,
  type SupabaseLike,
} from "@/modules/customers/data/supabase";
import { readDirectory } from "@/modules/customers/server/directory";

export default async function CustomersPage() {
  // Checked here too, not only in the customers frame (review S1, DL-2830).
  const me = await requireStaff("customers.view");
  const db = (await userClient()) as unknown as SupabaseLike;
  // Not waited for: the page's frame is sent at once and the list follows in the same answer.
  return (
    <CustomerDirectory
      first={readDirectory(me, createSupabaseCustomersRepository(db, me.tenantId))}
    />
  );
}
