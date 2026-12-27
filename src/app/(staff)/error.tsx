"use client";

import { PageBroke } from "@/core/shell/PageBroke";

/** The menu stays when one page breaks off. */
export default function StaffBroke(props: { error: unknown; retry: () => void }) {
  return <PageBroke {...props} framed />;
}
