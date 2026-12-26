"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Input, SectionSave, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { Field } from "@/modules/customers/components/Field";
import {
  isWeight,
  type ScorecardError,
  type ScorecardResult,
  type ScorecardSettings,
} from "../model";
import "@/modules/campaign-reports/components/campaign-reports.css";
import "./scorecards.css";

/** The Owner's settings of the scorecards: how the driver score is made, and the leaderboard. */
export function ScorecardSettingsScreen({
  initial,
  save,
}: {
  initial: ScorecardSettings;
  save: WithKey<(input: ScorecardSettings) => Promise<ScorecardResult>>;
}) {
  const router = useRouter();
  const [stored, setStored] = useState(initial);
  const [weight, setWeight] = useState(String(initial.deliveryWeight));
  const [board, setBoard] = useState(initial.leaderboard);
  const [errors, setErrors] = useState<ScorecardError[]>([]);
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);

  const typed = /^\d+$/.test(weight.trim()) ? Number(weight.trim()) : Number.NaN;
  const dirty = typed !== stored.deliveryWeight || board !== stored.leaderboard;

  const submit = async () => {
    setSaved(false);
    if (!isWeight(typed)) return setErrors(["weight_invalid"]);
    setErrors([]);
    setBusy(true);
    const next = { deliveryWeight: typed, leaderboard: board };
    const r = await keyedAnswer(save, "ScorecardSettingsScreen.save")(next);
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setStored(next);
    setSaved(true);
    router.refresh();
  };

  return (
    <div className="sc sc-settings">
      <header>
        <h1 className="sc-card__place">{t("scorecards.settings.title")}</h1>
        <p className="cr-muted">{t("scorecards.settings.hint")}</p>
      </header>
      <form
        className="sc-card"
        aria-label={t("scorecards.settings.title")}
        onSubmit={(e) => {
          e.preventDefault();
          void submit();
        }}
      >
        <h2 className="sc-card__place">{t("scorecards.settings.scoreTitle")}</h2>
        <div className="sc-weight">
          <Field
            label={t("scorecards.settings.delivery")}
            hint={t("scorecards.settings.deliveryHint")}
          >
            <Input
              inputMode="numeric"
              value={weight}
              onChange={(e) => setWeight(e.target.value)}
              maxLength={3}
            />
          </Field>
        </div>
        {isWeight(typed) ? (
          <p className="cr-muted" role="status">
            {t("scorecards.settings.rating", { n: 100 - typed })}
          </p>
        ) : null}
        <h2 className="sc-card__place">{t("scorecards.settings.boardTitle")}</h2>
        <Toggle
          label={t("scorecards.settings.board")}
          hint={t("scorecards.settings.boardHint")}
          checked={board}
          onChange={setBoard}
        />
        <SectionSave
          submit
          label={t("scorecards.settings.save")}
          busy={busy}
          saved={saved}
          dirty={dirty}
          errors={
            errors.length ? (
              <div className="sc-errors" role="alert">
                {errors.map((e) => (
                  <p key={e}>{t(`scorecards.errors.${e}`)}</p>
                ))}
              </div>
            ) : null
          }
        />
      </form>
    </div>
  );
}
