"use client";

import { useState } from "react";
import { t } from "@/core/i18n";
import { starRows, type WorkspaceType } from "../model";

type Row = "product" | "driver" | "service";
type State = "open" | "thanks" | "used" | "expired" | "not_found" | "failed";

/**
 * The customer's rating form (Phase 1 section 11.2): big star buttons, one main action. Shows only
 * the branch's trade name and the job date; HomeDesk is named at the foot (no white-labelling).
 */
export function RatingForm({
  code,
  trade,
  date,
  workspaceType,
}: {
  code: string;
  trade: string;
  date: string;
  workspaceType: WorkspaceType;
}) {
  const rows = starRows(workspaceType);
  const [values, setValues] = useState<Partial<Record<Row, number>>>({});
  const [comment, setComment] = useState("");
  const [state, setState] = useState<State>("open");
  const [busy, setBusy] = useState(false);
  const [missing, setMissing] = useState(false);

  const submit = async () => {
    if (rows.some((r) => !values[r])) {
      setMissing(true);
      return;
    }
    setMissing(false);
    setBusy(true);
    try {
      const res = await fetch(`/api/rate/${encodeURIComponent(code)}`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ ...values, comment: comment.trim() || null }),
      });
      const body = (await res.json()) as { state?: string };
      const s = body.state;
      setState(
        s === "thanks" || s === "used" || s === "expired" || s === "not_found" ? s : "failed",
      );
    } catch {
      setState("failed");
    }
    setBusy(false);
  };

  if (state === "thanks")
    return (
      <div role="status">
        <h1>{t("messaging.rate.thanks")}</h1>
        <p>{t("messaging.rate.thanksText", { trade })}</p>
      </div>
    );
  if (state === "used" || state === "expired" || state === "not_found")
    return (
      <p role="status">
        {t(
          state === "used"
            ? "messaging.rate.used"
            : state === "expired"
              ? "messaging.rate.expired"
              : "messaging.rate.notFound",
        )}
      </p>
    );

  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
      noValidate
      style={{ display: "grid", gap: "var(--space-4)" }}
    >
      <h1>{t("messaging.rate.title")}</h1>
      <p className="msg-muted">{t("messaging.rate.intro", { trade, date })}</p>
      {rows.map((row) => {
        const name = t(`messaging.rate.${row}`);
        return (
          <fieldset key={row}>
            <legend>{name}</legend>
            <div className="msg-stars">
              {[1, 2, 3, 4, 5].map((n) => (
                <button
                  key={n}
                  type="button"
                  className="msg-star"
                  aria-pressed={values[row] === n}
                  data-lit={(values[row] ?? 0) >= n ? "true" : "false"}
                  aria-label={t("messaging.rate.starLabel", { row: name, n })}
                  onClick={() => setValues((v) => ({ ...v, [row]: n }))}
                >
                  <span aria-hidden="true">{"\u2605"}</span>
                </button>
              ))}
            </div>
          </fieldset>
        );
      })}
      <label style={{ display: "grid", gap: "var(--space-2)" }}>
        <span>{t("messaging.rate.comment")}</span>
        <textarea value={comment} maxLength={1000} onChange={(e) => setComment(e.target.value)} />
      </label>
      {missing ? (
        <p className="msg-errors" role="alert">
          {t("messaging.rate.chooseAll")}
        </p>
      ) : null}
      {state === "failed" ? (
        <p className="msg-errors" role="alert">
          {t("messaging.rate.failed")}
        </p>
      ) : null}
      <button type="submit" className="msg-rate__submit" disabled={busy}>
        {busy ? t("messaging.rate.sending") : t("messaging.rate.submit")}
      </button>
    </form>
  );
}
