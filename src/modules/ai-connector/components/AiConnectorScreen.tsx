"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { formatClockTime, formatShortDate } from "@/core/dates";
import { t } from "@/core/i18n";
import { Button, Card, DataTable, PageHeader, Toggle, type Column } from "@/core/ui";
import "./ai-connector.css";

export interface ConnectorState {
  is_on: boolean;
  may_connect: boolean;
  has_permission: boolean;
  is_owner: boolean;
}

export interface Connection {
  id: string;
  ai_name: string;
  returns_to: string;
  staff_name: string;
  is_mine: boolean;
  connected_at: string;
  last_used_at: string | null;
}

type Result = { ok: true } | { ok: false; error: string };

const when = (iso: string) => {
  const d = new Date(iso);
  return `${formatShortDate(d)}, ${formatClockTime(d)}`;
};

export function AiConnectorScreen({
  state,
  link,
  connections,
  setOn,
  disconnect,
}: {
  state: ConnectorState;
  link: string;
  connections: Connection[];
  setOn: WithKey<(on: boolean) => Promise<Result>>;
  disconnect: WithKey<(id: string) => Promise<Result>>;
}) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function run(work: () => Promise<Result>, done?: string) {
    setBusy(true);
    setMessage(null);
    setError(null);
    const r = await work();
    setBusy(false);
    if (r.ok) {
      if (done) setMessage(done);
      router.refresh();
    } else setError(t(`aiConnector.settings.errors.${r.error}`));
  }

  async function copy() {
    setError(null);
    try {
      await navigator.clipboard.writeText(link);
      setMessage(t("aiConnector.settings.link.copied"));
    } catch {
      setError(t("aiConnector.settings.link.copyFailed"));
    }
  }

  const columns: Column<Connection>[] = [
    { key: "ai_name", header: t("aiConnector.settings.connections.assistant") },
    { key: "returns_to", header: t("aiConnector.settings.connections.returnsTo") },
    ...(state.is_owner
      ? [
          {
            key: "staff_name",
            header: t("aiConnector.settings.connections.person"),
            render: (r: Connection) =>
              r.is_mine ? t("aiConnector.settings.connections.you") : r.staff_name,
          },
        ]
      : []),
    {
      key: "connected_at",
      header: t("aiConnector.settings.connections.connected"),
      render: (r) => when(r.connected_at),
    },
    {
      key: "last_used_at",
      header: t("aiConnector.settings.connections.lastUsed"),
      render: (r) =>
        r.last_used_at ? when(r.last_used_at) : t("aiConnector.settings.connections.never"),
    },
    {
      key: "actions",
      header: "",
      align: "right",
      render: (r) => (
        <Button
          variant="danger"
          size="sm"
          disabled={busy}
          onClick={() =>
            run(() => keyed(disconnect)(r.id), t("aiConnector.settings.connections.disconnected"))
          }
        >
          {t("aiConnector.settings.connections.disconnect")}
        </Button>
      ),
    },
  ];

  return (
    <div className="app-stack">
      <PageHeader title={t("aiConnector.settings.title")} />
      <p className="aic-note">{t("aiConnector.settings.intro")}</p>
      {message ? (
        <p className="aic-status" role="status">
          {message}
        </p>
      ) : null}
      {error ? (
        <p className="aic-status" role="alert">
          {error}
        </p>
      ) : null}

      <Card title={t("aiConnector.settings.company.title")}>
        {state.is_owner ? (
          <Toggle
            checked={state.is_on}
            disabled={busy}
            label={t("aiConnector.settings.company.toggle")}
            hint={t("aiConnector.settings.company.hint")}
            onChange={(next) => run(() => keyed(setOn)(next))}
          />
        ) : (
          <p className="aic-note">
            {t(
              state.is_on ? "aiConnector.settings.company.on" : "aiConnector.settings.company.off",
            )}{" "}
            {t("aiConnector.settings.company.ownerOnly")}
          </p>
        )}
      </Card>

      <Card title={t("aiConnector.settings.link.title")}>
        {!state.has_permission ? (
          <p className="aic-note">{t("aiConnector.settings.link.noPermission")}</p>
        ) : (
          <div className="aic-consent">
            <p className="aic-note">{t("aiConnector.settings.link.hint")}</p>
            <div className="aic-link">
              <code aria-label={t("aiConnector.settings.link.title")}>{link}</code>
              <Button variant="primary" onClick={copy}>
                {t("aiConnector.settings.link.copy")}
              </Button>
            </div>
            {!state.is_on ? <p className="aic-note">{t("aiConnector.settings.link.off")}</p> : null}
            <h2 className="aic-h">{t("aiConnector.settings.how.title")}</h2>
            <ol className="aic-steps">
              <li>{t("aiConnector.settings.how.claude")}</li>
              <li>{t("aiConnector.settings.how.chatgpt")}</li>
              <li>{t("aiConnector.settings.how.other")}</li>
              <li>{t("aiConnector.settings.how.signIn")}</li>
            </ol>
          </div>
        )}
      </Card>

      <Card title={t("aiConnector.settings.can.title")}>
        <div className="aic-consent">
          <p className="aic-note">{t("aiConnector.settings.can.yes")}</p>
          <p className="aic-note">{t("aiConnector.settings.can.no")}</p>
        </div>
      </Card>

      <Card
        title={t(
          state.is_owner
            ? "aiConnector.settings.connections.titleOwner"
            : "aiConnector.settings.connections.title",
        )}
        flush
      >
        <DataTable
          columns={columns}
          rows={connections}
          empty={t("aiConnector.settings.connections.empty")}
        />
      </Card>
    </div>
  );
}
