import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { t } from "@/core/i18n";
import { PageHeader } from "@/core/ui";
import { CustomersProvider } from "@/modules/customers/components/CustomersProvider";
import { SearchResults } from "@/modules/customers/components/SearchResults";
import { customersViewer } from "@/modules/customers/server/viewer";
import { OrdersFound } from "@/modules/jobs/components/OrdersFound";
import type { FoundOrders } from "@/modules/jobs/model";
import "@/modules/customers/components/customers.css";

/**
 * Global search results: /search?q=… (the top bar's search box opens this page). Everybody may
 * search (Phase 1 section 6.1): orders by the rule of the board, customers for those who may see them.
 */
export default async function SearchPage({
  searchParams,
}: {
  searchParams: Promise<{ q?: string }>;
}) {
  const me = await requireStaff();
  const query = ((await searchParams).q ?? "").slice(0, 100);
  const db = await userClient();
  const [orders, viewer] = await Promise.all([
    db.rpc("find_orders", { p_query: query, p_limit: 20 }),
    can(me, "customers.view") ? customersViewer(me) : null,
  ]);
  return (
    <div className="cust-page">
      <PageHeader
        title={
          query.trim() ? t("customers.search.title", { query }) : t("customers.search.titleEmpty")
        }
      />
      {query.trim() || !viewer ? (
        <OrdersFound query={query} found={(orders.data as FoundOrders | null) ?? null} />
      ) : null}
      {viewer ? (
        <CustomersProvider viewer={viewer}>
          <SearchResults query={query} />
        </CustomersProvider>
      ) : null}
    </div>
  );
}
