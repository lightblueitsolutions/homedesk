import { PageMissing } from "@/core/shell/PageMissing";

/** An order, person or page that is not there: the menu stays (DL-6224). */
export default function StaffNotFound() {
  return <PageMissing framed />;
}
