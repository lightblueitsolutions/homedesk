"use client";

import { answered, isUnanswered } from "@/core/idempotency/keyed";
import { useRef, useState } from "react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import type { SmsOptionError, SmsOptionResult } from "../model";
import { SmsOptionErrors } from "./Errors";
import "./sms-options.css";

/**
 * "Send by SMS" beside a link button (rating link, tracking link). One request key per tap, so a
 * double tap sends one SMS; a new tap after a refusal or a success gets a new key.
 */
export function LinkSmsButton({
  jobId,
  kind,
  send,
  onSent,
}: {
  jobId: string;
  kind: "rating" | "tracking";
  send: (input: { jobId: string; requestKey: string }) => Promise<SmsOptionResult<{ sent: true }>>;
  onSent?: () => void;
}) {
  const [busy, setBusy] = useState(false);
  const [sent, setSent] = useState(false);
  const [errors, setErrors] = useState<SmsOptionError[]>([]);
  const key = useRef<string | null>(null);
  const go = async () => {
    if (busy) return;
    key.current ??= crypto.randomUUID();
    setBusy(true);
    setErrors([]);
    setSent(false);
    const requestKey = key.current;
    const r = await answered(() => send({ jobId, requestKey }));
    if (!isUnanswered(r)) key.current = null;
    setBusy(false);
    if (r.ok) {
      setSent(true);
      onSent?.();
    } else setErrors(r.errors);
  };
  return (
    <div className="smsopt-stack">
      <span className="smsopt-inline">
        <Button actsAtOnce size="sm" variant="secondary" disabled={busy} onClick={() => void go()}>
          {busy ? t("smsOptions.link.sending") : t("smsOptions.link.bySms")}
        </Button>
      </span>
      {sent ? (
        <p className="smsopt-ok" role="status">
          {kind === "rating" ? t("smsOptions.link.ratingSent") : t("smsOptions.link.trackingSent")}
        </p>
      ) : null}
      <SmsOptionErrors errors={errors} />
    </div>
  );
}
