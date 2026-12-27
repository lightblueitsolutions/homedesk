"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { ActionButton, Badge, Button, Card, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { JobReferral, ReferralResult, ReferrerMatch } from "../model";
import { ReferredByPicker } from "./ReferredByPicker";
import { ReferralErrors, useAction } from "./shared";
import "./referrals.css";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface ReferralJobActions {
  find: (mobile: string) => Promise<ReferrerMatch[]>;
  record: WithKey<
    (input: {
      jobId: string;
      kind: ReferrerMatch["kind"];
      referrerId: string;
    }) => Promise<ReferralResult<{ id: string; status: string }>>
  >;
  cancel: WithKey<
    (input: { referralId: string; reason: string }) => Promise<ReferralResult<{ id: string }>>
  >;
}

/**
 * "Referred by" on the job: who referred this customer and whether the reward is paid; before the
 * job is Completed, people who may change the job can add it if first entry missed it.
 */
export function ReferralJobCard({
  jobId,
  data,
  notSaved,
  actions,
  countryCode,
}: {
  countryCode: string;
  jobId: string;
  data: JobReferral;
  /** First entry could not save the referral: say so, and offer to add it here. */
  notSaved?: boolean;
  actions: ReferralJobActions;
}) {
  const formats = useFormats();
  const [pick, setPick] = useState<ReferrerMatch | null>(null);
  const [adding, setAdding] = useState(false);
  const [cancelling, setCancelling] = useState(false);
  const [reason, setReason] = useState("");
  const act = useAction();
  const r = data.referral;

  if (!r && !data.can_record) return null;

  return (
    <Card title={t("referrals.job.title")}>
      <div className="ref-stack">
        {notSaved && !r ? (
          <p className="ref-errors" role="alert">
            {t("referrals.job.notSaved")}
          </p>
        ) : null}
        {r ? (
          <>
            <p>
              <span className="ref-row__name">
                {r.name === null
                  ? t("referrals.job.nameHidden")
                  : r.name || t("referrals.picker.noName")}
              </span>
              <span className="ref-muted ref-small">
                {" · "}
                {t(`referrals.picker.kind.${r.kind}`)}
              </span>
            </p>
            <p>
              <Badge
                tone={
                  r.status === "rewarded" ? "brand" : r.status === "waiting" ? "warn" : "neutral"
                }
              >
                {t(`referrals.job.status.${r.status}`)}
              </Badge>{" "}
              <span className="ref-muted ref-small">
                {r.status === "rewarded"
                  ? t("referrals.job.rewardedOn", {
                      date: formats.date(r.rewarded_at),
                      job: r.rewarded_job_number ?? "",
                    }) +
                    (r.voucher_name
                      ? ` ${t(
                          r.voucher_taken_back
                            ? "referrals.job.voucherTakenBack"
                            : "referrals.job.voucherGiven",
                          { name: r.voucher_name },
                        )}`
                      : "")
                  : r.status === "waiting"
                    ? t("referrals.job.waitingHint")
                    : (r.cancel_reason ?? "")}
              </span>
            </p>
            {data.can_cancel && !cancelling ? (
              <div className="ref-actions">
                <Button variant="ghost" size="sm" onClick={() => setCancelling(true)}>
                  {t("referrals.job.cancel")}
                </Button>
              </div>
            ) : null}
            {cancelling ? (
              <>
                <Field label={t("referrals.job.cancelReason")}>
                  <Input
                    value={reason}
                    maxLength={300}
                    onChange={(e) => setReason(e.target.value)}
                  />
                </Field>
                <div className="ref-actions">
                  <Button variant="ghost" onClick={() => setCancelling(false)}>
                    {t("referrals.common.back")}
                  </Button>
                  <ActionButton
                    busyLabel={t("core.feel.working")}
                    variant="danger"
                    disabled={act.busy}
                    onAction={() =>
                      act
                        .run(() =>
                          keyedAnswer(
                            actions.cancel,
                            "ReferralJobCard.cancel",
                          )({ referralId: r.id, reason }),
                        )
                        .then((ok) => ok && setCancelling(false))
                    }
                    doneLabel={false}
                  >
                    {t("referrals.job.cancelConfirm")}
                  </ActionButton>
                </div>
              </>
            ) : null}
          </>
        ) : !adding ? (
          <div className="ref-actions">
            <Button variant="secondary" onClick={() => setAdding(true)}>
              {t("referrals.job.add")}
            </Button>
          </div>
        ) : (
          <>
            <ReferredByPicker
              countryCode={countryCode}
              value={pick}
              onChange={setPick}
              find={actions.find}
              disabled={act.busy}
            />
            <div className="ref-actions">
              <Button variant="ghost" onClick={() => setAdding(false)}>
                {t("referrals.common.back")}
              </Button>
              <ActionButton
                variant="primary"
                disabled={!pick || act.busy}
                onAction={() =>
                  pick &&
                  act
                    .run(() =>
                      keyedAnswer(
                        actions.record,
                        "ReferralJobCard.record",
                      )({ jobId, kind: pick.kind, referrerId: pick.id }),
                    )
                    .then((ok) => ok && setAdding(false))
                }
                doneLabel={false}
              >
                {t("referrals.job.save")}
              </ActionButton>
            </div>
          </>
        )}
        <ReferralErrors errors={act.errors} />
      </div>
    </Card>
  );
}
