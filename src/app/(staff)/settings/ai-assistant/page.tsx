import type { Metadata } from "next";
import { can } from "@/core/auth/access";
import { requireSetting } from "@/modules/settings/server/frame";
import { userClient } from "@/core/auth/supabase";
import { t } from "@/core/i18n";
import { Card, PageHeader } from "@/core/ui";
import { AiActivityTable } from "@/modules/ai-assistant/components/AiActivityTable";
import { AiSwitch, DisconnectButton } from "@/modules/ai-assistant/components/AiForms";
import { ConnectionsTable } from "@/modules/ai-assistant/components/ConnectionsTable";
import { filterQuery, filtersFrom } from "@/modules/ai-assistant/lib/view";
import {
  aiActivity,
  aiAssistantSettings,
  companyTimeZone,
} from "@/modules/ai-assistant/server/data";
import "@/modules/access/ui/admin/admin.css";
import "@/modules/ai-assistant/components/ai-assistant.css";

export const metadata: Metadata = {
  title: `${t("aiAssistant.settings.title")} · ${t("shell.product.name")}`,
};

type Params = Promise<Record<string, string | string[] | undefined>>;

/**
 * Rule Settings, General, AI Assistant (standard 6.1 §22.4): the company's switch (Off by
 * default), every connected AI app with View activity, Disconnect and Disconnect all, and AI
 * Activity for every person (§22.7), one person at a time with the User filter. Every change here
 * is audited by the database, which also checks who may see and change it.
 */
export default async function AiAssistantSettingsPage({ searchParams }: { searchParams: Params }) {
  const me = await requireSetting("ai_assistant.view", "/settings/ai-assistant");
  const filters = filtersFrom(await searchParams);
  const manage = can(me, "ai_assistant.manage");
  const db = await userClient();
  const [settings, activity, timeZone, { data: people }, { data: roles }] = await Promise.all([
    aiAssistantSettings(),
    aiActivity(true, filters),
    companyTimeZone(),
    db.from("staff_profiles").select("id, full_name").order("full_name").limit(1000),
    db.from("roles").select("id, name").eq("is_active", true).order("name"),
  ]);
  const rows = settings?.connections ?? [];
  const acts = activity ?? [];
  const apps = [
    ...new Set([...rows.map((r) => r.ai_app), ...acts.map((a) => a.ai_app ?? "").filter(Boolean)]),
  ].sort();
  const qs = filterQuery(filters);
  const mayExport = can(me, "access.export_activity_log");

  return (
    <div className="app-stack">
      <PageHeader
        title={t("aiAssistant.settings.title")}
        meta={<span className="adm-muted">{t("aiAssistant.settings.scope")}</span>}
      />
      <p className="adm-muted">{t("aiAssistant.settings.description")}</p>

      <Card title={t("aiAssistant.settings.accessTitle")}>
        <div className="aia-stack">
          <AiSwitch
            kind="tenant"
            checked={settings?.on === true}
            disabled={!manage}
            label={t("aiAssistant.settings.switchLabel")}
            hint={t("aiAssistant.settings.switchHelp")}
            confirmOff={t("aiAssistant.settings.confirmOff")}
            testId="ai-tenant-switch"
          />
          <p className="aia-note">{t("aiAssistant.settings.rolesNote")}</p>
        </div>
      </Card>

      <Card
        title={t("aiAssistant.settings.connectionsTitle")}
        subtitle={
          rows.length ? t("aiAssistant.common.connectedCount", { count: rows.length }) : undefined
        }
        actions={
          manage && rows.length ? (
            <DisconnectButton
              scope="all"
              label={t("aiAssistant.common.disconnectAll")}
              confirm={t("aiAssistant.settings.confirmAll")}
              variant="secondary"
            />
          ) : undefined
        }
        flush
      >
        <ConnectionsTable rows={rows} timeZone={timeZone} manage={manage} />
      </Card>

      <section id="ai-activity" className="aia-anchor">
        <Card
          title={t("aiAssistant.settings.activityTitle")}
          subtitle={t("aiAssistant.settings.activityDesc")}
          flush
        >
          <AiActivityTable
            rows={acts}
            timeZone={timeZone}
            filters={filters}
            apps={apps}
            people={((people ?? []) as { id: string; full_name: string }[]).map((p) => ({
              id: p.id,
              name: p.full_name,
            }))}
            roles={(roles ?? []) as { id: string; name: string }[]}
            exportHref={
              mayExport ? `/settings/ai-assistant/export${qs ? `?${qs}` : ""}` : undefined
            }
            action="/settings/ai-assistant#ai-activity"
          />
        </Card>
      </section>
    </div>
  );
}
