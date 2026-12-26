"use client";

import { PageBroke } from "@/core/shell/PageBroke";

export default function Broke(props: { error: unknown; retry: () => void }) {
  return <PageBroke {...props} />;
}
