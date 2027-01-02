"use client";

import { useState } from "react";
import { LogOut } from "lucide-react";
import { t } from "@/core/i18n";
import { signOutHere } from "@/modules/access/ui/sign-out";

/**
 * The one-click Sign Out pinned at the foot of the left menu, always in sight without scrolling
 * (standard 6.1 section 9.3). It signs out exactly as the top-bar button does: offline work is sent
 * first and saved jobs are removed from the device, then the session ends.
 */
export function RailSignOut({ signInPath }: { signInPath: string }) {
  const [busy, setBusy] = useState(false);
  async function signOut() {
    if (busy) return;
    setBusy(true);
    // Still signed in when it did not get through: the button can be pressed again.
    if (!(await signOutHere(signInPath))) setBusy(false);
  }
  return (
    <button
      type="button"
      className="rail-menu__item rail-menu__signout hd-focusable"
      onClick={() => void signOut()}
      disabled={busy}
      aria-busy={busy || undefined}
    >
      <span className="rail-menu__icon" aria-hidden="true">
        <LogOut />
      </span>
      <span className="rail-menu__label">{t("access.session.signOut")}</span>
    </button>
  );
}
