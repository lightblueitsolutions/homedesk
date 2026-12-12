"use client";

import { useState, useTransition } from "react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { Select } from "@/core/ui";
import { t } from "@/core/i18n";

export interface PickerBranch {
  id: string;
  name: string;
}

/**
 * The top-bar branch picker for people who work in two or more branches (standard 6.1 section
 * 9.2, Ibrahim's answer 11). Switching reads the page again without a browser reload: the data,
 * the clock and the formats follow the chosen branch. A page whose address names a branch drops
 * that so the pick applies.
 */
export function BranchPicker({
  branches,
  active,
  save,
}: {
  branches: readonly PickerBranch[];
  active: string | null;
  save: (branchId: string | null) => Promise<boolean>;
}) {
  const router = useRouter();
  const pathname = usePathname();
  const search = useSearchParams();
  const [value, setValue] = useState(active ?? "");
  const [busy, start] = useTransition();
  if (branches.length < 2) return null;

  const change = async (next: string) => {
    const before = value;
    setValue(next);
    const ok = await save(next || null).catch(() => false);
    if (!ok) {
      setValue(before);
      return;
    }
    const params = new URLSearchParams(search?.toString() ?? "");
    const hadBranch = params.has("b") || params.has("branch");
    params.delete("b");
    params.delete("branch");
    const qs = params.toString();
    start(() => {
      if (hadBranch) router.replace(qs ? `${pathname}?${qs}` : pathname);
      else router.refresh();
    });
    // Boards and the bell keep their own live data: the same signal as the Refresh button.
    window.dispatchEvent(new Event("hd:refresh"));
  };

  return (
    <span className="app-branch-picker" data-busy={busy ? "true" : undefined}>
      <Select
        aria-label={t("shell.topbar.branchPicker")}
        value={value}
        disabled={busy}
        onChange={(e) => void change(e.target.value)}
        options={[
          { value: "", label: t("shell.topbar.allBranches") },
          ...branches.map((b) => ({ value: b.id, label: b.name })),
        ]}
      />
    </span>
  );
}
