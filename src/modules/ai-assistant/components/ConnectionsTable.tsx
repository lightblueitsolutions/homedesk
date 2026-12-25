"use client";

import Link from "next/link";
import { t } from "@/core/i18n";
import { DataTable, type Column } from "@/core/ui";
import { formatWhen, type AiConnectionRow } from "../lib/view";
import { DisconnectButton } from "./AiForms";
import { useFormats } from "@/core/regional/RegionalProvider";

/**
 * Rule Settings, AI Assistant, Connections (§22.4): every live connection in the company, with
 * View activity (that person's AI Activity) and, for those who may manage, Disconnect.
 */
export function ConnectionsTable({
  rows,
  manage,
}: {
  rows: AiConnectionRow[];
  manage: boolean;
}) {
  const formats = useFormats();
  const columns: Column<AiConnectionRow>[] = [
    {
      key: "user_name",
      header: t("aiAssistant.settings.colUser"),
      render: (r) => r.user_name ?? "—",
    },
    {
      key: "role_name",
      header: t("aiAssistant.settings.colRole"),
      render: (r) => r.role_name ?? "—",
    },
    { key: "ai_app", header: t("aiAssistant.settings.colApp") },
    {
      key: "connected_at",
      header: t("aiAssistant.common.connectedOn"),
      render: (r) => formatWhen(r.connected_at, formats),
    },
    {
      key: "last_used_at",
      header: t("aiAssistant.common.lastUsed"),
      render: (r) => formatWhen(r.last_used_at, formats),
    },
    {
      key: "actions",
      header: "",
      align: "right",
      render: (r) => (
        <div className="aia-row-actions">
          {r.staff_id ? (
            <Link
              href={`/settings/ai-assistant?user=${encodeURIComponent(r.staff_id)}#ai-activity`}
              className="adm-link-button adm-link-button--secondary"
            >
              {t("aiAssistant.common.viewActivity")}
            </Link>
          ) : null}
          {manage ? (
            <DisconnectButton id={r.id} label={t("aiAssistant.common.disconnect")} />
          ) : null}
        </div>
      ),
    },
  ];
  return (
    <DataTable
      columns={columns}
      rows={rows}
      empty={<p className="aia-empty">{t("aiAssistant.common.noApp")}</p>}
    />
  );
}
