import { PageLoading } from "@/core/ui/PageLoading";

/** Recycle bin: list rows while they load (section 25.1). */
export default function Loading() {
  return <PageLoading shape="list" />;
}
