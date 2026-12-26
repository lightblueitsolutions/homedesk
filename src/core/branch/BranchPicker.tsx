"use client";

import { useEffect, useRef, useState, useTransition } from "react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { Select, toast } from "@/core/ui";
import { t } from "@/core/i18n";

/**
 * The pages that open on the picked branch, and the name each one gives the branch in its address
 * (they read it with pageBranch). Every other page keeps its own branch filter when a pick is made.
 */
export const FOLLOWS_PICK: Readonly<Record<string, string>> = {
  "/": "b",
  "/dashboard": "b",
  "/jobs": "b",
  "/today/sheet": "b",
  "/jobs/batches": "branch",
};

export interface PickerBranch {
  id: string;
  name: string;
}

/**
 * The top-bar branch picker for people who work in two or more branches (standard 6.1 section
 * 9.2, Ibrahim's answer 11). Switching reads the page again without a browser reload: the data and
 * the clock follow the chosen branch. A page that follows the pick drops the branch from its own
 * address so the pick applies.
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
  const [drawn, setDrawn] = useState(active);
  const [saving, setSaving] = useState(0);
  const [busy, start] = useTransition();
  // The page's own answer wins when it changes (a location closed since, a pick made in the other
  // menu), but not while a pick is being saved: the answer to an earlier pick must not move the box
  // under someone who picked again. The box itself stays the same one, so focus stays in it.
  if (drawn !== active) {
    setDrawn(active);
    if (saving === 0) setValue(active ?? "");
  }
  // The page as it is when the save returns, not as it was when the pick was made.
  const now = useRef({ pathname, search, active });
  useEffect(() => {
    now.current = { pathname, search, active };
  }, [pathname, search, active]);
  const latest = useRef(0);
  if (branches.length < 2) return null;

  const change = async (next: string) => {
    const pick = ++latest.current;
    setValue(next);
    setSaving((n) => n + 1);
    const ok = await save(next || null).catch(() => false);
    setSaving((n) => n - 1);
    if (pick !== latest.current) return; // a later pick has taken over
    if (!ok) {
      setValue(now.current.active ?? "");
      toast.error(t("shell.topbar.branchPickerFailed"));
      return;
    }
    const params = new URLSearchParams(now.current.search?.toString() ?? "");
    const name = FOLLOWS_PICK[pathname];
    // Someone who moved on to another page meanwhile stays there.
    const hadBranch = name !== undefined && params.has(name) && now.current.pathname === pathname;
    if (hadBranch) params.delete(name);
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
        aria-busy={busy || undefined}
        onChange={(e) => void change(e.target.value)}
        options={[
          { value: "", label: t("shell.topbar.allBranches") },
          ...branches.map((b) => ({ value: b.id, label: b.name })),
        ]}
      />
    </span>
  );
}
