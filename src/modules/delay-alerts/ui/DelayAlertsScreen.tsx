"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  COMPLETE_RANGE,
  DISPATCH_RANGE,
  delayProblems,
  type DelayErrorKey,
  type DelayPatch,
  type DelayResult,
  type DelaySettings,
} from "../model";
import "./delay-alerts.css";

const RECIPIENTS = [
  ["isAssignedAlerted", "assigned"],
  ["isBranchManagerAlerted", "managers"],
  ["isReceptionistAlerted", "receptionists"],
] as const;

const patchOf = (s: DelaySettings): DelayPatch => ({
  dispatchWithinMinutes: s.dispatchWithinMinutes,
  completeWithinMinutes: s.completeWithinMinutes,
  isAssignedAlerted: s.isAssignedAlerted,
  isBranchManagerAlerted: s.isBranchManagerAlerted,
  isReceptionistAlerted: s.isReceptionistAlerted,
});

/** A typed number of minutes, or NaN when the box is empty or not a whole number. */
const minutes = (v: string) => (/^\d+$/.test(v.trim()) ? Number(v.trim()) : Number.NaN);

function WorkspaceCard({
  settings,
  save,
}: {
  settings: DelaySettings;
  save: WithKey<(id: string, patch: DelayPatch) => Promise<DelayResult>>;
}) {
  const router = useRouter();
  const [dispatch, setDispatch] = useState(String(settings.dispatchWithinMinutes));
  const [complete, setComplete] = useState(String(settings.completeWithinMinutes));
  const [flags, setFlags] = useState(patchOf(settings));
  const [errors, setErrors] = useState<DelayErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const titleId = `da-${settings.id}`;

  const submit = async () => {
    setSaved(false);
    const patch: DelayPatch = {
      ...flags,
      dispatchWithinMinutes: minutes(dispatch),
      completeWithinMinutes: minutes(complete),
    };
    const problems = delayProblems(patch);
    if (problems.length) {
      setErrors(problems);
      return;
    }
    setBusy(true);
    setErrors([]);
    const r = await keyed(save)(settings.id, patch);
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
    setSaved(true);
    router.refresh();
  };

  return (
    <form
      className="da-card"
      aria-labelledby={titleId}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <h2 className="da-card__title" id={titleId}>
        {settings.workspaceName}
        {settings.isWorkspaceActive ? null : (
          <span className="da-muted"> · {t("delayAlerts.inactive")}</span>
        )}
      </h2>
      <div className="da-limits">
        <Field
          label={t("delayAlerts.dispatchWithin")}
          hint={t("delayAlerts.dispatchHint", {
            min: DISPATCH_RANGE[0],
            max: DISPATCH_RANGE[1],
          })}
        >
          <Input
            inputMode="numeric"
            value={dispatch}
            onChange={(e) => setDispatch(e.target.value)}
          />
        </Field>
        <Field
          label={t("delayAlerts.completeWithin")}
          hint={t("delayAlerts.completeHint", {
            min: COMPLETE_RANGE[0],
            max: COMPLETE_RANGE[1],
          })}
        >
          <Input
            inputMode="numeric"
            value={complete}
            onChange={(e) => setComplete(e.target.value)}
          />
        </Field>
      </div>
      <fieldset className="da-who">
        <legend>{t("delayAlerts.who")}</legend>
        {RECIPIENTS.map(([key, label]) => (
          <Toggle
            key={key}
            checked={flags[key]}
            label={t(`delayAlerts.recipients.${label}`)}
            onChange={(on) => setFlags((f) => ({ ...f, [key]: on }))}
          />
        ))}
      </fieldset>
      {errors.length ? (
        <div className="da-errors" role="alert">
          {errors.map((e) => (
            <p key={e}>{t(`delayAlerts.errors.${e}`)}</p>
          ))}
        </div>
      ) : null}
      {saved ? (
        <p className="da-note" role="status">
          {t("delayAlerts.saved")}
        </p>
      ) : null}
      <div className="da-buttons">
        <ActionButton busy={busy} doneLabel={false} variant="primary" type="submit">
          {t("delayAlerts.save")}
        </ActionButton>
      </div>
    </form>
  );
}

/**
 * Delay alerts (Phase 2 section 10): for each workspace, how many minutes a home service may wait
 * to be sent out and to be finished, and who gets the alert. The minutes count only the branch's
 * opening hours; the database checks every minute and alerts once.
 */
export function DelayAlertsScreen({
  workspaces,
  save,
}: {
  workspaces: DelaySettings[];
  save: WithKey<(id: string, patch: DelayPatch) => Promise<DelayResult>>;
}) {
  return (
    <div className="da-screen">
      <header className="da-head">
        <h1 className="da-title">{t("delayAlerts.title")}</h1>
        <p className="da-muted">{t("delayAlerts.hint")}</p>
      </header>
      {workspaces.length === 0 ? (
        <p className="da-muted">{t("delayAlerts.none")}</p>
      ) : (
        workspaces.map((w) => <WorkspaceCard key={w.id} settings={w} save={save} />)
      )}
    </div>
  );
}
