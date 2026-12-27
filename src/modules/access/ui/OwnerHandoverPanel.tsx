"use client";

import { useState } from "react";
import { Button, Field, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { takeKey } from "@/core/idempotency/keyed";
import { errorKey, postJson } from "./post";
import "./auth.css";

export interface OpenHandover {
  id: string;
  kind: "grant" | "transfer";
  status: "confirming" | "waiting_receiver";
  isMine: boolean;
  fromName: string;
  toName: string;
  fromNewRole: string | null;
}

type Step = "choose" | "code" | "waiting" | "incoming" | "done" | "ended";

/**
 * Owner handover (standard 5.6, DL-2884). The Owner chooses add or hand over and confirms with a
 * code from their own email; the receiver then confirms with their own code. Nothing changes
 * until both codes are right. The server and the database check every step.
 */
export function OwnerHandoverPanel({
  open,
  target,
  roles,
}: {
  /** The handover the signed-in person is part of, if any. */
  open: OpenHandover | null;
  /** The person the Owner chose with "Make Owner", when starting one. */
  target: { id: string; name: string } | null;
  /** Roles the Owner may step down to (no Owner-like role). */
  roles: Array<{ id: string; name: string }>;
}) {
  const [handover, setHandover] = useState<OpenHandover | null>(open);
  const [step, setStep] = useState<Step>(
    open
      ? open.isMine
        ? open.status === "confirming"
          ? "code"
          : "waiting"
        : "incoming"
      : "choose",
  );
  const [kind, setKind] = useState<"grant" | "transfer">("grant");
  const [roleId, setRoleId] = useState("");
  const [code, setCode] = useState("");
  const [sentTo, setSentTo] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function call(action: string, body: Record<string, unknown>) {
    setBusy(true);
    setError(null);
    const one = takeKey(`owner-handover:${action}`, body);
    const res = await postJson("/api/access/owner-handover", {
      action,
      ...body,
      requestKey: one.key,
    });
    one.answered({ status: res.status, error: res.data.error });
    setBusy(false);
    return res;
  }

  function showError(key: string) {
    setError(t(`access.handover.errors.${key}`));
  }

  async function start() {
    if (!target) return;
    if (kind === "transfer" && !roleId) return showError("role_invalid");
    const res = await call("start", {
      toStaffId: target.id,
      kind,
      ...(kind === "transfer" ? { fromNewRoleId: roleId } : {}),
    });
    if (!res.ok) return showError(errorKey(res.data));
    const id = typeof res.data.handoverId === "string" ? res.data.handoverId : null;
    if (id) {
      setHandover({
        id,
        kind,
        status: "confirming",
        isMine: true,
        fromName: "",
        toName: target.name,
        fromNewRole: roles.find((r) => r.id === roleId)?.name ?? null,
      });
      setStep("code");
    }
    afterSend(res.data);
  }

  function afterSend(data: Record<string, unknown>) {
    const outcome = typeof data.outcome === "string" ? data.outcome : "unavailable";
    if (outcome === "sent") {
      setSentTo(typeof data.email === "string" ? data.email : null);
      setCode("");
    } else {
      showError(outcome === "too_many" ? "too_many" : outcome);
    }
  }

  async function resend(action: "resend_from" | "send_to") {
    if (!handover) return;
    const res = await call(action, { handoverId: handover.id });
    if (!res.ok) return showError(errorKey(res.data));
    afterSend(res.data);
  }

  async function confirm(action: "confirm_from" | "confirm_to") {
    if (!handover || !/^\d{6}$/.test(code)) return showError("wrong");
    const res = await call(action, { handoverId: handover.id, code });
    if (!res.ok) return showError(errorKey(res.data));
    const outcome = typeof res.data.outcome === "string" ? res.data.outcome : "unavailable";
    if (outcome !== "ok") {
      setCode("");
      if (outcome === "expired") setStep("ended");
      return showError(outcome);
    }
    if (action === "confirm_from") {
      setStep("waiting");
      setSentTo(null);
      setCode("");
    } else {
      setStep("done");
    }
  }

  async function cancel() {
    if (!handover) return;
    const res = await call("cancel", { handoverId: handover.id });
    if (!res.ok) return showError(errorKey(res.data));
    setStep("ended");
  }

  const errorLine = error ? (
    <p className="auth-error" role="alert">
      {error}
    </p>
  ) : null;

  const codeEntry = (action: "confirm_from" | "confirm_to") => (
    <>
      {sentTo ? (
        <p className="auth-note" role="status">
          {t("access.handover.codeSentTo", { email: sentTo })}
        </p>
      ) : null}
      <Field label={t("access.code.otpLabel")} id="handover-code">
        <Input
          id="handover-code"
          value={code}
          inputMode="numeric"
          autoComplete="one-time-code"
          maxLength={6}
          mono
          onChange={(e) => setCode(e.target.value.replace(/\D/g, "").slice(0, 6))}
        />
      </Field>
      <div className="adm-buttons">
        <Button
          variant="primary"
          disabled={busy || code.length !== 6}
          onClick={() => void confirm(action)}
        >
          {action === "confirm_to" ? t("access.handover.accept") : t("access.handover.confirm")}
        </Button>
        <Button
          variant="secondary"
          disabled={busy}
          onClick={() => void resend(action === "confirm_from" ? "resend_from" : "send_to")}
        >
          {t("access.handover.resend")}
        </Button>
      </div>
    </>
  );

  if (step === "done") {
    return (
      <p className="adm-note" role="status">
        {t("access.handover.done")}
      </p>
    );
  }
  if (step === "ended") {
    return (
      <div className="app-stack">
        {errorLine}
        <p className="adm-muted">{t("access.handover.ended")}</p>
      </div>
    );
  }
  if (step === "choose") {
    if (!target) return <p className="adm-muted">{t("access.handover.none")}</p>;
    return (
      <section className="adm-panel app-stack">
        <h2 className="adm-panel__title">
          {t("access.handover.startTitle", { name: target.name })}
        </h2>
        <p className="adm-muted">{t("access.handover.startLine", { name: target.name })}</p>
        {errorLine}
        <Field label={t("access.handover.kind")} id="handover-kind">
          <Select
            id="handover-kind"
            value={kind}
            onChange={(e) => setKind(e.target.value === "transfer" ? "transfer" : "grant")}
            options={[
              { value: "grant", label: t("access.handover.kindGrant", { name: target.name }) },
              {
                value: "transfer",
                label: t("access.handover.kindTransfer", { name: target.name }),
              },
            ]}
          />
        </Field>
        {kind === "transfer" ? (
          <Field label={t("access.handover.newRole")} id="handover-role">
            <Select
              id="handover-role"
              value={roleId}
              onChange={(e) => setRoleId(e.target.value)}
              options={[
                { value: "", label: t("access.handover.chooseRole") },
                ...roles.map((r) => ({ value: r.id, label: r.name })),
              ]}
            />
          </Field>
        ) : null}
        <div className="adm-buttons">
          <Button variant="primary" disabled={busy} onClick={() => void start()}>
            {t("access.handover.sendCode")}
          </Button>
        </div>
      </section>
    );
  }
  if (!handover) return <p className="adm-muted">{t("access.handover.none")}</p>;
  if (step === "code") {
    return (
      <section className="adm-panel app-stack">
        <h2 className="adm-panel__title">
          {t("access.handover.startTitle", { name: handover.toName })}
        </h2>
        {errorLine}
        {codeEntry("confirm_from")}
        <Button actsAtOnce variant="ghost" disabled={busy} onClick={() => void cancel()}>
          {t("access.handover.cancelHandover")}
        </Button>
      </section>
    );
  }
  if (step === "waiting") {
    return (
      <section className="adm-panel app-stack">
        {errorLine}
        <p className="adm-note">{t("access.handover.waitingLine", { name: handover.toName })}</p>
        <Button actsAtOnce variant="secondary" disabled={busy} onClick={() => void cancel()}>
          {t("access.handover.cancelHandover")}
        </Button>
      </section>
    );
  }
  // The receiver.
  return (
    <section className="adm-panel app-stack">
      <h2 className="adm-panel__title">
        {t("access.handover.incomingTitle", { name: handover.fromName })}
      </h2>
      <p className="adm-muted">
        {handover.kind === "transfer"
          ? t("access.handover.incomingTransfer", {
              name: handover.fromName,
              role: handover.fromNewRole ?? "-",
            })
          : t("access.handover.incomingGrant")}
      </p>
      {errorLine}
      {sentTo ? (
        codeEntry("confirm_to")
      ) : (
        <div className="adm-buttons">
          <Button variant="primary" disabled={busy} onClick={() => void resend("send_to")}>
            {t("access.handover.incomingSend")}
          </Button>
        </div>
      )}
      <Button actsAtOnce variant="ghost" disabled={busy} onClick={() => void cancel()}>
        {t("access.handover.decline")}
      </Button>
    </section>
  );
}
