"use client";

import { useState } from "react";
import { t } from "@/core/i18n";
import { ActionButton, useSoftNavigate } from "@/core/ui";
import { hrefWith, type ReportFilters, type ReportOptions } from "../model";
import { hasFilters, ReportFilterFields } from "./ReportFilterFields";

/**
 * The filters of a report. Show changes the address and keeps the report on the screen until the new
 * rows arrive (standard 8.1 section 25.6). Before the page is ready it is a plain form.
 */
export function ReportFilterForm({
  path,
  options,
  filters,
  sayAll,
}: {
  path: string;
  options: ReportOptions;
  /** What the rows on the screen were read with. */
  filters: ReportFilters;
  sayAll?: boolean;
}) {
  const [value, setValue] = useState(filters);
  const [pending, navigate] = useSoftNavigate();
  if (!hasFilters(options)) return null;
  return (
    <form
      method="get"
      action={path}
      className="cr-filters cr-filters__form"
      aria-label={t("reports.filters.label")}
      aria-busy={pending}
      onSubmit={(e) => {
        e.preventDefault();
        navigate(hrefWith(path, value));
      }}
    >
      <ReportFilterFields options={options} value={value} onChange={setValue} sayAll={sayAll} />
      <div className="cr-filters__go">
        <ActionButton
          type="submit"
          variant="primary"
          busy={pending}
          busyLabel={t("core.feel.loading")}
          doneLabel={false}
        >
          {t("reports.filters.show")}
        </ActionButton>
      </div>
    </form>
  );
}
