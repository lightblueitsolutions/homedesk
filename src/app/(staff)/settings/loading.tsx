import { PageLoading } from "@/core/ui/PageLoading";

/**
 * Every Settings screen: the Settings menu frame stays (it is the layout), and the panel area shows
 * a title and form cards while the screen loads (section 25.1).
 */
export default function Loading() {
  return <PageLoading shape="form" />;
}
