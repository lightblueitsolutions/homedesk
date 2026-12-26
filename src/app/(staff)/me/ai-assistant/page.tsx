import type { Metadata } from "next";
import Link from "next/link";
import { headers } from "next/headers";
import { requireStaff } from "@/core/auth/access";
import { t } from "@/core/i18n";
import { Card, PageHeader } from "@/core/ui";
import { AiActivityTable } from "@/modules/ai-assistant/components/AiActivityTable";
import { AiSwitch, CopyLink, DisconnectButton } from "@/modules/ai-assistant/components/AiForms";
import {
  CONNECT_PATH,
  filtersFrom,
  formatWhen,
  refusalText,
  statusLine,
} from "@/modules/ai-assistant/lib/view";
import { aiActivity, myAiState } from "@/modules/ai-assistant/server/data";
import "@/modules/access/ui/admin/admin.css";
import "@/modules/ai-assistant/components/ai-assistant.css";
import { getFormats } from "@/core/regional/server";

export const metadata: Metadata = {
  title: `${t("aiAssistant.mine.title")} · ${t("shell.product.name")}`,
};

type Params = Promise<Record<string, string | string[] | undefined>>;

/** This site's address, for the link to paste (the configured site address first). */
function origin(h: Headers): string {
  const configured = process.env.NEXT_PUBLIC_SITE_URL?.trim();
  if (configured) {
    try {
      return new URL(configured).origin;
    } catch {
      // fall through to this request's address
    }
  }
  const host = h.get("x-forwarded-host") ?? h.get("host") ?? "localhost";
  const proto = h.get("x-forwarded-proto") ?? (host.startsWith("localhost") ? "http" : "https");
  return `${proto}://${host}`;
}

/**
 * My profile, AI Assistant (standard 6.1 §22.6): the person's own status, My AI access (Off by
 * default), and only once it is On the link to paste into an AI app with numbered steps; every
 * connected AI app as a card with Disconnect, and the person's own AI Activity. The user menu shows
 * it when the person's role has "AI assistant (MCP)" and the plan includes it; opening the address
 * otherwise says why it is not available.
 */
export default async function MyAiAssistantPage({ searchParams }: { searchParams: Params }) {
  const me = await requireStaff();
  const filters = filtersFrom(await searchParams);
  const link = `${origin(await headers())}${CONNECT_PATH}`;
  const [s, activity, formats] = await Promise.all([
    myAiState(),
    aiActivity(false, filters),
    getFormats(me.tenantId),
  ]);
  const rows = s?.connections ?? [];
  const acts = activity ?? [];
  const available = !!s && s.plan_ok && s.role_ok;
  const switchedOn = available && s?.user_on === true;
  const apps = [
    ...new Set([...rows.map((r) => r.ai_app), ...acts.map((a) => a.ai_app ?? "").filter(Boolean)]),
  ].sort();
  const why = refusalText(s?.refusal ?? (s && !s.plan_ok ? "plan" : "role_off"));

  return (
    <div className="app-stack">
      <PageHeader title={t("aiAssistant.mine.title")} breadcrumbs={[t("aiAssistant.mine.crumb")]} />
      <div className="aia-grid">
        <Card
          title={t("aiAssistant.mine.title")}
          subtitle={available ? statusLine(rows) : t("aiAssistant.mine.notAvailable")}
        >
          <div className="aia-stack">
            <p className="aia-text" data-testid="ai-status">
              {available ? statusLine(rows) : why}
            </p>
            {available ? (
              <AiSwitch
                kind="my"
                checked={switchedOn}
                label={t("aiAssistant.mine.switchLabel")}
                hint={t("aiAssistant.mine.switchHelp")}
                testId="ai-my-switch"
              />
            ) : null}
            {available && !switchedOn ? (
              <p className="aia-note" data-testid="ai-switch-first">
                {t("aiAssistant.mine.switchFirst")}
              </p>
            ) : null}
          </div>
        </Card>

        {switchedOn ? (
          <Card
            title={t("aiAssistant.mine.connectTitle")}
            subtitle={t("aiAssistant.mine.connectMeta")}
          >
            <div className="aia-stack">
              <div className="aia-link">
                <code data-testid="ai-connect-link">{link}</code>
                <CopyLink value={link} />
              </div>
              <p className="aia-text">{t("aiAssistant.mine.stepsTitle")}</p>
              <ol className="aia-steps" data-testid="ai-connect-steps">
                <li>{t("aiAssistant.mine.step1")}</li>
                <li>{t("aiAssistant.mine.step2")}</li>
                <li>{t("aiAssistant.mine.step3")}</li>
                <li>{t("aiAssistant.mine.step4")}</li>
                <li>{t("aiAssistant.mine.step5")}</li>
              </ol>
              <p className="aia-note">{t("aiAssistant.mine.otherApps")}</p>
            </div>
          </Card>
        ) : null}

        <div className="aia-wide">
          <Card
            title={t("aiAssistant.mine.appsTitle")}
            subtitle={
              rows.length
                ? t("aiAssistant.common.connectedCount", { count: rows.length })
                : undefined
            }
            actions={
              rows.length ? (
                <DisconnectButton
                  scope="mine"
                  label={t("aiAssistant.common.disconnectAll")}
                  confirm={t("aiAssistant.mine.confirmAll")}
                  variant="secondary"
                />
              ) : undefined
            }
          >
            {rows.length ? (
              <ul className="aia-cards">
                {rows.map((r) => (
                  <li key={r.id} className="aia-card" data-testid="my-ai-connection">
                    <p className="aia-card-name">{r.ai_app}</p>
                    <dl className="aia-facts">
                      <dt>{t("aiAssistant.common.connectedOn")}</dt>
                      <dd>{formatWhen(r.connected_at, formats)}</dd>
                      <dt>{t("aiAssistant.common.lastUsed")}</dt>
                      <dd>{formatWhen(r.last_used_at, formats)}</dd>
                      <dt>{t("aiAssistant.common.actions7d")}</dt>
                      <dd>{r.actions_7d ?? 0}</dd>
                    </dl>
                    <div className="aia-row-actions">
                      <DisconnectButton id={r.id} label={t("aiAssistant.common.disconnect")} />
                      <Link
                        href={`/me/ai-assistant?ai_app=${encodeURIComponent(r.ai_app)}#activity`}
                        className="adm-link-button adm-link-button--secondary"
                      >
                        {t("aiAssistant.common.viewActivity")}
                      </Link>
                    </div>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="aia-note">{t("aiAssistant.common.noApp")}</p>
            )}
          </Card>
        </div>

        <section id="activity" className="aia-wide aia-anchor">
          <Card
            title={t("aiAssistant.mine.activityTitle")}
            subtitle={t("aiAssistant.mine.activityMeta")}
            flush
          >
            <AiActivityTable
              rows={acts}
              filters={filters}
              apps={apps}
              action="/me/ai-assistant#activity"
            />
          </Card>
        </section>

        <p className="aia-note aia-wide" data-testid="ai-bottom-line">
          {t("aiAssistant.mine.bottomLine")}
        </p>
      </div>
    </div>
  );
}
