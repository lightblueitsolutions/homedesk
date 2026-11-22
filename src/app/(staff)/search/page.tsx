import { requireStaff } from "@/core/auth/access";
import { CustomersProvider } from "@/modules/customers/components/CustomersProvider";
import { SearchResults } from "@/modules/customers/components/SearchResults";
import { customersViewer } from "@/modules/customers/server/viewer";
import "@/modules/customers/components/customers.css";

export const dynamic = "force-dynamic";

/** Global search results: /search?q=… (the top bar's search box opens this page). */
export default async function SearchPage({
  searchParams,
}: {
  searchParams: Promise<{ q?: string }>;
}) {
  const me = await requireStaff("customers.view");
  const { q } = await searchParams;
  return (
    <CustomersProvider viewer={await customersViewer(me)}>
      <SearchResults query={(q ?? "").slice(0, 100)} />
    </CustomersProvider>
  );
}
