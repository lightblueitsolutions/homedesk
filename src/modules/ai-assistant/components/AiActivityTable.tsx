"use client";

import Link from "next/link";
import { t } from "@/core/i18n";
import { Badge, Button, DataTable, Input, Select, type Column } from "@/core/ui";
import {
  activityText,
  formatWhen,
  type ActivityFilterValues,
  type AiActivityRow,
} from "../lib/view";
import { useFormats } from "@/core/regional/RegionalProvider";

/**
 * AI Activity (standard 6.1 §22.7): date and time, AI app, the action in plain words, the record
 * it touched with a link, and done or refused. `people` adds the person and role columns and
 * filters (the company-wide list); without it, it is the person's own list.
 */
export function AiActivityTable({
  rows,
  filters,
  apps,
  people,
  roles,
  exportHref,
  action,
}: {
  rows: AiActivityRow[];
  filters: ActivityFilterValues;
  apps: string[];
  people?: { id: string; name: string }[];
  roles?: { id: string; name: string }[];
  exportHref?: string;
  /** The page the filter form reloads. */
  action: string;
}) {
  const formats = useFormats();
  const columns: Column<AiActivityRow>[] = [
    {
      key: "at",
      header: t("aiAssistant.activity.colWhen"),
      render: (r) => formatWhen(r.at, formats),
    },
    ...(people
      ? [
          {
            key: "user_name",
            header: t("aiAssistant.activity.colUser"),
            render: (r: AiActivityRow) => r.user_name ?? "—",
          },
          {
            key: "role_name",
            header: t("aiAssistant.activity.colRole"),
            render: (r: AiActivityRow) => r.role_name ?? "—",
          },
        ]
      : []),
    {
      key: "ai_app",
      header: t("aiAssistant.activity.colApp"),
      render: (r) => r.ai_app ?? "—",
    },
    { key: "action", header: t("aiAssistant.activity.colAction"), render: (r) => activityText(r) },
    {
      key: "link",
      header: t("aiAssistant.activity.colRecord"),
      render: (r) =>
        r.link ? (
          <Link href={r.link} className="hd-focusable">
            {t("aiAssistant.activity.open")}
          </Link>
        ) : (
          "—"
        ),
    },
    {
      key: "result",
      header: t("aiAssistant.activity.colResult"),
      render: (r) =>
        r.result === "refused" ? (
          <Badge tone="warn">{t("aiAssistant.activity.refused")}</Badge>
        ) : (
          <Badge tone="brand">{t("aiAssistant.activity.done")}</Badge>
        ),
    },
  ];

  return (
    <div>
      <form
        className="aia-filters"
        method="get"
        action={action}
        role="search"
        aria-label={t("aiAssistant.activity.filterLabel")}
      >
        {people ? (
          <label className="adm-muted" htmlFor="ai-f-user">
            {t("aiAssistant.activity.colUser")}
            <Select
              id="ai-f-user"
              name="user"
              defaultValue={filters.user ?? ""}
              options={[
                { value: "", label: t("aiAssistant.activity.anyone") },
                ...people.map((p) => ({ value: p.id, label: p.name })),
              ]}
            />
          </label>
        ) : null}
        {roles ? (
          <label className="adm-muted" htmlFor="ai-f-role">
            {t("aiAssistant.activity.colRole")}
            <Select
              id="ai-f-role"
              name="role"
              defaultValue={filters.role ?? ""}
              options={[
                { value: "", label: t("aiAssistant.activity.anyRole") },
                ...roles.map((r) => ({ value: r.id, label: r.name })),
              ]}
            />
          </label>
        ) : null}
        <label className="adm-muted" htmlFor="ai-f-app">
          {t("aiAssistant.activity.colApp")}
          <Select
            id="ai-f-app"
            name="ai_app"
            defaultValue={filters.ai_app ?? ""}
            options={[
              { value: "", label: t("aiAssistant.activity.anyApp") },
              ...apps.map((a) => ({ value: a, label: a })),
            ]}
          />
        </label>
        <label className="adm-muted" htmlFor="ai-f-from">
          {t("aiAssistant.activity.from")}
          <Input id="ai-f-from" name="from" type="date" defaultValue={filters.from ?? ""} />
        </label>
        <label className="adm-muted" htmlFor="ai-f-to">
          {t("aiAssistant.activity.to")}
          <Input id="ai-f-to" name="to" type="date" defaultValue={filters.to ?? ""} />
        </label>
        <label className="adm-muted" htmlFor="ai-f-kind">
          {t("aiAssistant.activity.kind")}
          <Select
            id="ai-f-kind"
            name="kind"
            defaultValue={filters.kind ?? ""}
            options={[
              { value: "", label: t("aiAssistant.activity.both") },
              { value: "viewed", label: t("aiAssistant.activity.viewed") },
              { value: "changed", label: t("aiAssistant.activity.changed") },
            ]}
          />
        </label>
        <div className="aia-filter-buttons">
          <Button type="submit" variant="secondary">
            {t("aiAssistant.activity.filter")}
          </Button>
          {exportHref ? (
            <a className="adm-link-button adm-link-button--secondary" href={exportHref} download>
              {t("aiAssistant.activity.export")}
            </a>
          ) : null}
        </div>
      </form>
      <DataTable
        columns={columns}
        rows={rows}
        empty={<p className="aia-empty">{t("aiAssistant.activity.empty")}</p>}
      />
    </div>
  );
}
