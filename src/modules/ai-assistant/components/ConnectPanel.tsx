"use client";
import { answered } from "@/core/idempotency/keyed";

import { useEffect, useState, useTransition } from "react";
import { t } from "@/core/i18n";
import { allowConnect, cancelConnect, confirmAgain, type ConnectResult } from "../server/actions";
import "./ai-assistant.css";

interface Who {
  name: string;
  username: string;
  company: string;
  role: string;
}

/**
 * The steps of the AI connect page (standard 6.1 §22.2): refusal, "confirm it is you", the
 * Allow screen, Done. Plain words throughout; no error codes and nothing about any other company.
 */
export function ConnectPanel({
  authorizationId,
  view,
  appName,
  redirectUrl,
  refusal,
  who,
}: {
  authorizationId: string;
  view: "expired" | "redirect" | "refused" | "confirm" | "allow";
  appName: string;
  redirectUrl?: string;
  refusal?: string;
  who?: Who;
}) {
  const [busy, start] = useTransition();
  const [result, setResult] = useState<ConnectResult | null>(null);

  const done = result?.ok ? result : null;
  const cancelled = result && !result.ok && result.error === "cancelled";
  const goTo = done?.url ?? (cancelled ? result.cancelledUrl : undefined) ?? redirectUrl;
  useEffect(() => {
    if (!goTo) return;
    const timer = setTimeout(() => window.location.assign(goTo), done ? 1500 : 0);
    return () => clearTimeout(timer);
  }, [goTo, done]);

  const act = (fn: (id: string) => Promise<ConnectResult>) =>
    start(async () => setResult(await answered(() => fn(authorizationId))));

  const whoBlock = who ? (
    <dl className="aia-who" data-testid="connect-who">
      <dt>{t("aiAssistant.connect.signedInAs")}</dt>
      <dd>
        {who.name} <span className="aia-muted">{`(${who.username})`}</span>
      </dd>
      <dt>{t("aiAssistant.connect.company")}</dt>
      <dd>{who.company}</dd>
      <dt>{t("aiAssistant.connect.app")}</dt>
      <dd>{appName}</dd>
    </dl>
  ) : null;

  if (done) {
    return (
      <div className="aia-stack" data-testid="connect-done" role="status">
        <h2 className="aia-done">{t("aiAssistant.connect.doneTitle")}</h2>
        <p className="aia-text">{t("aiAssistant.connect.done", { app: done.appName })}</p>
        <a href={done.url} className="auth-primary aia-linkbutton">
          {t("aiAssistant.connect.goBack", { app: done.appName })}
        </a>
      </div>
    );
  }
  if (cancelled) {
    return (
      <p className="aia-text" role="status">
        {t("aiAssistant.connect.cancelled")}
      </p>
    );
  }
  if (view === "redirect") {
    return (
      <p className="aia-text" role="status">
        {t("aiAssistant.connect.redirecting")}
      </p>
    );
  }
  if (view === "expired") {
    return (
      <p className="aia-text" data-testid="connect-expired">
        {t("aiAssistant.connect.expired")}
      </p>
    );
  }
  const failed =
    result && !result.ok && result.error !== "cancelled"
      ? result.error === "expired"
        ? t("aiAssistant.connect.expired")
        : result.error === "no_connection"
          ? t("core.errors.noConnection")
          : result.error
      : null;
  const cancelButton = (label: string) => (
    <button
      data-acts-at-once=""
      type="button"
      className="auth-secondary"
      disabled={busy}
      onClick={() => act(cancelConnect)}
    >
      {label}
    </button>
  );

  if (view === "refused") {
    return (
      <div className="aia-stack" data-testid="connect-refused">
        {whoBlock}
        <p className="auth-error" role="alert">
          {refusal}
        </p>
        {cancelButton(t("aiAssistant.connect.close"))}
      </div>
    );
  }
  if (view === "confirm") {
    return (
      <div className="aia-stack" data-testid="connect-confirm">
        {whoBlock}
        <p className="auth-note">{t("aiAssistant.connect.confirmText")}</p>
        <form action={confirmAgain.bind(null, authorizationId)}>
          <button type="submit" className="auth-primary" disabled={busy}>
            {t("aiAssistant.connect.confirmButton")}
          </button>
        </form>
        {cancelButton(t("aiAssistant.connect.cancel"))}
      </div>
    );
  }
  return (
    <div className="aia-stack" data-testid="connect-allow">
      {whoBlock}
      <p className="aia-text">{t("aiAssistant.connect.allowText", { role: who?.role ?? "" })}</p>
      {failed ? (
        <p className="auth-error" role="alert">
          {failed}
        </p>
      ) : null}
      <div className="aia-decide">
        <button
          data-acts-at-once=""
          type="button"
          className="auth-primary"
          disabled={busy}
          onClick={() => act(allowConnect)}
        >
          {t("aiAssistant.connect.allow")}
        </button>
        {cancelButton(t("aiAssistant.connect.cancel"))}
      </div>
    </div>
  );
}
