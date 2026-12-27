import { PageMissing } from "@/core/shell/PageMissing";

/** Any address that does not exist, and a missing page outside the menu (DL-6224). */
export default function NotFound() {
  return <PageMissing />;
}
