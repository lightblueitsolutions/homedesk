import { CustomersProvider } from "@/modules/customers/components/CustomersProvider";
import { SearchResults } from "@/modules/customers/components/SearchResults";
import "@/modules/customers/components/customers.css";

export const dynamic = "force-dynamic";

/** Global search results: /search?q=… (the top bar's search box opens this page). */
export default async function SearchPage({
  searchParams,
}: {
  searchParams: Promise<{ q?: string }>;
}) {
  const { q } = await searchParams;
  const devData = process.env.VERCEL_ENV !== "production";
  return (
    <CustomersProvider devData={devData}>
      <SearchResults query={(q ?? "").slice(0, 100)} />
    </CustomersProvider>
  );
}
