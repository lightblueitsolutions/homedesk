"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Button, Input, Select, toast } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { useFormats } from "@/core/regional/RegionalProvider";
import { shiftDay, dayIn, zonedToIso } from "@/core/regional/days";
import { Field } from "@/modules/customers/components/Field";
import {
  CALL_OUTCOMES,
  DECLINED_REASONS,
  type CallInput,
  type CallOutcome,
  type DeclinedReason,
  type PlanCall,
  type PlanStatus,
  type RecurringErrorKey,
  type RecurringResult,
} from "../model";
import { RecurringErrors } from "./parts";

export type SaveCall = WithKey<
  (
    i: CallInput,
  ) => Promise<RecurringResult<{ plan_id: string; status: PlanStatus; next_on: string | null }>>
>;

/**
 * What the customer said (Phase 2 section 5.4): one big button for each answer, then only what
 * that answer needs. A reminder call has "Yes, make the order now", which opens First entry.
 */
export function CallPanel({
  itemId,
  planId,
  purpose,
  makeOrderHref,
  timeZone,
  save,
}: {
  itemId: string | null;
  planId: string | null;
  purpose: PlanCall["call_purpose"];
  makeOrderHref?: string;
  timeZone: string;
  save: SaveCall;
}) {
  const router = useRouter();
  const [outcome, setOutcome] = useState<CallOutcome | null>(null);
  const [next, setNext] = useState("");
  const [why, setWhy] = useState<DeclinedReason | "">("");
  const [reason, setReason] = useState("");
  const [backOn, setBackOn] = useState("");
  const [errors, setErrors] = useState<RecurringErrorKey[]>([]);

  const today = dayIn(timeZone);
  const unanswered = outcome === "no_answer" || outcome === "not_reachable";
  const asksNext = Boolean(itemId) && (outcome === "call_later" || unanswered);
  const label = (o: CallOutcome) =>
    purpose !== "confirm" && o === "confirmed" && makeOrderHref
      ? t("recurring.call.yesNoOrder")
      : purpose !== "confirm" && o === "declined"
        ? t("recurring.call.noThisTime")
        : t(`recurring.outcome.${o}`);

  const submit = async () => {
    if (!outcome) return;
    const nextCallAt = asksNext && next ? zonedToIso(next, timeZone) : null;
    const declined = outcome === "declined";
    if (outcome === "call_later" && !nextCallAt) return setErrors(["next_call_required"]);
    if (declined && (!why || (why === "other" && !reason.trim())))
      return setErrors(["reason_required"]);
    setErrors([]);
    const r = await keyedAnswer(
      save,
      "CallPanel.save",
    )({
      itemId,
      planId,
      outcome,
      declinedReason: declined && why ? why : null,
      reason: declined ? reason.trim() : "",
      nextCallAt,
      callBackOn: declined && purpose === "confirm" ? backOn : "",
    });
    if (!r.ok) return setErrors(r.errors);
    toast.success(
      unanswered && r.data.status === "paused"
        ? t("recurring.call.savedPaused")
        : t("recurring.call.saved", { outcome: label(outcome) }),
    );
    setOutcome(null);
    setNext("");
    setWhy("");
    setReason("");
    setBackOn("");
    router.refresh();
  };

  return (
    <section className="rec-stack" aria-labelledby="rec-call-title">
      <h2 id="rec-call-title" className="cmp-h2">
        {t("recurring.call.whatHappened")}
      </h2>
      <div className="rec-outcomes">
        {makeOrderHref ? <Link href={makeOrderHref}>{t("recurring.call.makeOrder")}</Link> : null}
        {CALL_OUTCOMES.filter((o) => itemId || o !== "call_later").map((o) => (
          <button
            key={o}
            type="button"
            aria-pressed={outcome === o}
            onClick={() => {
              setOutcome(o);
              setErrors([]);
              if (o === "call_later" && !next) setNext(`${shiftDay(today, 1)}T10:00`);
            }}
          >
            {label(o)}
          </button>
        ))}
      </div>
      {outcome ? (
        <div className="rec-stack">
          {asksNext ? (
            <Field
              label={t("recurring.call.nextCall")}
              required={outcome === "call_later"}
              hint={outcome === "call_later" ? undefined : t("recurring.call.nextCallDefault")}
            >
              <Input type="datetime-local" value={next} onChange={(e) => setNext(e.target.value)} />
            </Field>
          ) : null}
          {outcome === "declined" ? (
            <>
              <Field label={t("recurring.call.whyNot")} required>
                <Select
                  value={why}
                  onChange={(e) => setWhy(e.target.value as DeclinedReason | "")}
                  options={[
                    { value: "", label: t("recurring.form.choose") },
                    ...DECLINED_REASONS.map((d) => ({
                      value: d,
                      label: t(`recurring.declinedReason.${d}`),
                    })),
                  ]}
                />
              </Field>
              <Field label={t("recurring.call.whyNotNote")} required={why === "other"}>
                <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
              </Field>
              {purpose === "confirm" ? (
                <Field
                  label={t("recurring.fields.callBackOn")}
                  hint={t("recurring.call.callBackHint")}
                >
                  <Input
                    type="date"
                    value={backOn}
                    min={today}
                    max={shiftDay(today, 366)}
                    onChange={(e) => setBackOn(e.target.value)}
                  />
                </Field>
              ) : null}
            </>
          ) : null}
          <RecurringErrors errors={errors} />
          <div className="cmp-actions">
            <Button variant="ghost" onClick={() => setOutcome(null)}>
              {t("recurring.common.cancel")}
            </Button>
            <ActionButton variant="primary" doneLabel={false} onAction={submit}>
              {t("recurring.call.save")}
            </ActionButton>
          </div>
        </div>
      ) : null}
    </section>
  );
}

/** Earlier calls, newest first. */
export function CallLines({ calls }: { calls: PlanCall[] }) {
  const formats = useFormats();
  if (!calls.length) return <p className="cmp-muted">{t("recurring.plan.callsEmpty")}</p>;
  return (
    <ul className="cmp-timeline">
      {calls.map((c) => (
        <li key={c.id}>
          <span className="cmp-timeline__head">
            <span>{formats.dateTime(c.at)}</span>
            <span>
              {c.call_purpose === "confirm"
                ? t("recurring.purpose.confirm")
                : c.for_on
                  ? t(`recurring.purpose.${c.call_purpose}`, { date: formats.date(c.for_on) })
                  : t(`recurring.purpose.${c.call_purpose}NoDate`)}
            </span>
            {c.by ? <span>{c.by}</span> : null}
          </span>
          <p>
            {[
              t(`recurring.outcome.${c.outcome}`),
              c.declined_reason ? t(`recurring.declinedReason.${c.declined_reason}`) : null,
              c.reason_text,
              c.call_back_at
                ? t("recurring.list.callBack", { date: formats.dateTime(c.call_back_at) })
                : null,
            ]
              .filter(Boolean)
              .join(" · ")}
            {c.made_order ? (
              <>
                {" · "}
                <Link className="cmp-link" href={`/jobs/${c.made_order.id}`}>
                  {c.made_order.job_number}
                </Link>
              </>
            ) : null}
          </p>
        </li>
      ))}
    </ul>
  );
}
