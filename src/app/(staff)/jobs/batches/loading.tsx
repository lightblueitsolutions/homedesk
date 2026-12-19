import { PageLoading } from "@/core/ui/PageLoading";

/** Route batches: list rows while they load (section 25.1). */
export default function Loading() {
  return <PageLoading shape="list" />;
}
