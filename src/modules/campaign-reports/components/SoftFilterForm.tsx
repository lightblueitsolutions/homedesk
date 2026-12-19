"use client";

import type { ReactNode } from "react";
import { t } from "@/core/i18n";
import { ActionButton, useSoftNavigate } from "@/core/ui";

/**
 * The report's period and location form. Without a script it is a plain form that reloads the page
 * (it still works before the page is ready); once the page is ready, Show changes only the address,
 * keeps the report on screen until the new figures arrive and keeps the scroll position
 * (standard 8.1 section 25.6), and the button shows it is working at once (section 25.4).
 */
export function SoftFilterForm({
  path,
  className,
  children,
}: {
  path: string;
  className?: string;
  children: ReactNode;
}) {
  const [pending, navigate] = useSoftNavigate();
  return (
    <form
      method="get"
      action={path}
      className={className}
      aria-busy={pending}
      onSubmit={(e) => {
        e.preventDefault();
        const q = new URLSearchParams();
        for (const [k, v] of new FormData(e.currentTarget))
          if (typeof v === "string" && v) q.set(k, v);
        navigate(q.size ? `${path}?${q.toString()}` : path);
      }}
    >
      {children}
      <div className="cr-filters__go">
        <ActionButton
          type="submit"
          variant="primary"
          busy={pending}
          busyLabel={t("core.feel.loading")}
          doneLabel={false}
        >
          {t("campaignReports.common.show")}
        </ActionButton>
      </div>
    </form>
  );
}
