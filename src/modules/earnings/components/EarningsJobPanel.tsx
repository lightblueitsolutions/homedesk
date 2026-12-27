"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { ActionButton, Button, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { sharesValid, type EarningsResult, type JobEarnings } from "../model";
import { EarningsErrors, LineRow, useAction } from "./shared";
import { TeamFixDialog, type CorrectTeamAction } from "./TeamFixDialog";

/**
 * The incentives part of a job sheet: the lines of this job the person may see, and, when the
 * workspace splits team incentives by set percentages, the team's shares (DL-112). Who may correct a
 * finished order can also say here who really did it (DL-6208).
 */
export function EarningsJobPanel({
  jobId,
  data,
  currency,
  setShares,
  correctTeam,
}: {
  jobId: string;
  data: JobEarnings;
  currency: string;
  setShares: WithKey<
    (input: {
      jobId: string;
      shares: Array<{ staffId: string; percent: string }>;
    }) => Promise<EarningsResult<{ job_id: string }>>
  >;
  correctTeam: CorrectTeamAction;
}) {
  const team = data.shares?.team ?? [];
  const [values, setValues] = useState<string[]>(
    team.map((m) => (m.share_percent === null ? "" : String(Number(m.share_percent)))),
  );
  const [fixing, setFixing] = useState(false);
  const { busy, errors, run } = useAction();
  const total = values.reduce((sum, v) => sum + (Number(v) || 0), 0);
  const notSet = team.some((m) => m.share_percent === null);
  const showShares = data.shares && team.length >= 2;

  if (!data.lines.length && !showShares && !data.team_fix) return null;

  return (
    <section className="earn-panel" aria-label={t("earnings.job.title")}>
      <h2 className="earn-section__title">{t("earnings.job.title")}</h2>
      {data.lines.length ? (
        <ul className="earn-list">
          {data.lines.map((l) => (
            <LineRow key={l.id} line={l} currency={currency} showPerson />
          ))}
        </ul>
      ) : (
        <p className="earn-muted">{t("earnings.job.none")}</p>
      )}

      {showShares ? (
        <div className="earn-shares">
          <h3 className="earn-section__title">{t("earnings.job.sharesTitle")}</h3>
          <p className="earn-muted">{t("earnings.job.sharesHint")}</p>
          {notSet ? <p className="earn-muted">{t("earnings.job.sharesNotSet")}</p> : null}
          {team.map((m, i) => (
            <div key={m.staff_id} className="earn-share">
              <Field label={t("earnings.job.shareFor", { name: m.name })}>
                <Input
                  inputMode="decimal"
                  value={values[i] ?? ""}
                  disabled={!data.shares?.can_edit}
                  onChange={(e) => setValues(values.map((v, j) => (j === i ? e.target.value : v)))}
                />
              </Field>
            </div>
          ))}
          <p className={total === 100 ? "earn-muted" : "earn-strong"}>
            {t("earnings.job.sharesTotal", { percent: Math.round(total * 100) / 100 })}
          </p>
          <EarningsErrors errors={errors} />
          {data.shares?.can_edit ? (
            <div>
              <ActionButton
                variant="secondary"
                disabled={busy || !sharesValid(values)}
                onAction={() =>
                  run(() =>
                    keyedAnswer(
                      setShares,
                      "EarningsJobPanel.setShares",
                    )({
                      jobId,
                      shares: team.map((m, i) => ({
                        staffId: m.staff_id,
                        percent: values[i] ?? "",
                      })),
                    }),
                  )
                }
                doneLabel={false}
              >
                {t("earnings.job.saveShares")}
              </ActionButton>
            </div>
          ) : null}
        </div>
      ) : null}
      {data.team_fix ? (
        <div>
          <Button variant="secondary" onClick={() => setFixing(true)}>
            {t("earnings.job.fixTeam")}
          </Button>
        </div>
      ) : null}
      {fixing && data.team_fix ? (
        <TeamFixDialog
          jobId={jobId}
          fix={data.team_fix}
          correct={correctTeam}
          onClose={() => setFixing(false)}
        />
      ) : null}
    </section>
  );
}
