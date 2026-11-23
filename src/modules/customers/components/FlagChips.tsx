"use client";

import { Badge } from "@/core/ui";
import type { FlagChip } from "../types";

export function FlagChips({ flags }: { flags: FlagChip[] }) {
  if (!flags.length) return null;
  return (
    <span className="cust-flags">
      {flags.map((f) => (
        <Badge key={f.flag_type_id} tone={f.tone} dot={false}>
          {f.name}
        </Badge>
      ))}
    </span>
  );
}
