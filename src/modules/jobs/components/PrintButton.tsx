"use client";

import { Button, Icon } from "@/core/ui";

/** Opens the browser's print window (receipt printer, A4 or "Save as PDF"). */
export function PrintButton({ label }: { label: string }) {
  return (
    <Button
      variant="primary"
      icon={<Icon name="receipt" size={16} />}
      onClick={() => window.print()}
    >
      {label}
    </Button>
  );
}
