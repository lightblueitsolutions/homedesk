"use client";

import Link from "next/link";
import { useState } from "react";
import { ActionButton, Button, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { zonedToIso } from "@/core/regional/days";
import { Field } from "@/modules/customers/components/Field";
import {
  CALL_OUTCOMES,
  outcomeNeeds,
  tomorrowLocal,
  type CallOutcome,
  type LeadsErrorKey,
  type LeadsResult,
} from "../model";
import { LeadsErrors } from "./LeadsErrors";

export interface OutcomeInput {
  outcome: CallOutcome;
  nextCallAt: string | null;
  reason: string | null;
  note: string | null;
  requestKey: string;
}

/**
 * What happened on the call (Phase 2 section 4.3): one big button per outcome, then only what that
 * outcome needs (the next call time, the reason), and Save. "Interested — convert now" opens First
 * entry with the number and name filled in. Phone first: buttons fill the width and stack.
 */
export function OutcomePanel({
  convertHref,
  timeZone,
  save,
  onSaved,
  outcomes = CALL_OUTCOMES,
}: {
  convertHref: string;
  timeZone: string;
  save: (input: OutcomeInput) => Promise<LeadsResult<unknown>>;
  onSaved: (outcome: CallOutcome) => void;
  /** The answers to choose from: a customer is not "Already a customer". */
  outcomes?: readonly CallOutcome[];
}) {
  const [outcome, setOutcome] = useState<CallOutcome | null>(null);
  const [next, setNext] = useState("");
  const [reason, setReason] = useState("");
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<LeadsErrorKey[]>([]);
  // One key per call being recorded, so a double tap or a retry saves it once.
  const [requestKey, setRequestKey] = useState(() => crypto.randomUUID());

  const pick = (o: CallOutcome) => {
    setOutcome(o);
    setErrors([]);
    const needs = outcomeNeeds(o);
    if ((needs.nextCall || o === "no_answer" || o === "not_reachable") && !next)
      setNext(tomorrowLocal(new Date(), timeZone));
  };

  const needs = outcome ? outcomeNeeds(outcome) : { nextCall: false, reason: false };
  const showNext =
    outcome === "interested_later" || outcome === "no_answer" || outcome === "not_reachable";

  const submit = async () => {
    if (!outcome) return;
    const iso = showNext && next ? zonedToIso(next, timeZone) : null;
    if (needs.nextCall && !iso) return setErrors(["next_call_required"]);
    if (needs.reason && !reason.trim()) return setErrors(["reason_required"]);
    setBusy(true);
    setErrors([]);
    const r = await save({
      outcome,
      nextCallAt: iso,
      reason: needs.reason ? reason.trim() : null,
      note: note.trim() || null,
      requestKey,
    });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setRequestKey(crypto.randomUUID());
    setOutcome(null);
    setReason("");
    setNote("");
    setNext("");
    onSaved(outcome);
  };

  return (
    <section className="leads-outcomes" aria-labelledby="leads-outcomes-title">
      <h2 id="leads-outcomes-title" className="leads-h2">
        {t("leads.call.whatHappened")}
      </h2>
      <div className="leads-outcomes__grid">
        <Link href={convertHref} className="leads-outcome leads-outcome--convert hd-focusable">
          {t("leads.outcomes.interested_convert")}
        </Link>
        {outcomes.map((o) => (
          <button
            key={o}
            type="button"
            className="leads-outcome hd-focusable"
            aria-pressed={outcome === o}
            onClick={() => pick(o)}
          >
            {t(`leads.outcomes.${o}`)}
          </button>
        ))}
      </div>
      {outcome ? (
        <div className="leads-outcomes__form">
          {showNext ? (
            <Field
              label={t("leads.call.nextCall")}
              required={needs.nextCall}
              hint={needs.nextCall ? undefined : t("leads.call.nextCallDefault")}
            >
              <Input type="datetime-local" value={next} onChange={(e) => setNext(e.target.value)} />
            </Field>
          ) : null}
          {needs.reason ? (
            <Field label={t("leads.call.reason")} required>
              <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
            </Field>
          ) : null}
          <Field label={t("leads.call.note")}>
            <Input value={note} maxLength={1000} onChange={(e) => setNote(e.target.value)} />
          </Field>
          <LeadsErrors errors={errors} />
          <div className="leads-actions">
            <Button variant="ghost" onClick={() => setOutcome(null)}>
              {t("leads.common.cancel")}
            </Button>
            <ActionButton variant="primary" busy={busy} onAction={submit} doneLabel={false}>
              {t("leads.call.save")}
            </ActionButton>
          </div>
        </div>
      ) : null}
    </section>
  );
}
