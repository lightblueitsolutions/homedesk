"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import { useOnce } from "@/core/idempotency/use-once";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Badge, Button, Dialog, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { type JobOffers, type OffersResult } from "../model";
import { OffersErrors, useOffersAction } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface JobOffersActions {
  setUrgent: (input: {
    jobIds: string[];
    isUrgent: boolean;
    reason: string | null;
    requestKey: string;
  }) => Promise<OffersResult>;
  decideCompensation: WithKey<
    (input: {
      compensationId: string;
      approve: boolean;
      reason: string | null;
    }) => Promise<OffersResult>
  >;
}

/**
 * The job sheet's "Urgent and delivery" card (Phase 3 section 8): the Urgent switch and its
 * surcharge, free delivery on the bill, and the late-delivery compensation with Approve or Decline
 * for the people who may decide.
 */
export function JobOffersCard({
  data,
  currency,
  actions,
  urgentNotSaved = false,
}: {
  data: JobOffers;
  currency: string;
  actions: JobOffersActions;
  /** First entry could not mark the orders urgent (DL-1425). */
  urgentNotSaved?: boolean;
}) {
  const formats = useFormats();
  const router = useRouter();
  const money = (n: number) => formats.money(n, currency);
  const urgent = useOffersAction();
  const decide = useOffersAction();
  // Each choice has its own key: "off" after an unanswered "on" is never answered as the "on".
  const once = useOnce();
  const [askReason, setAskReason] = useState(false);
  const [reason, setReason] = useState("");
  const [declining, setDeclining] = useState(false);
  const [declineReason, setDeclineReason] = useState("");
  const comp = data.compensation;

  const setUrgent = async (on: boolean, why: string | null) => {
    const ok = await urgent.run(() =>
      once(actions.setUrgent, { jobIds: [data.job_id], isUrgent: on, reason: why }),
    );
    if (ok) {
      setAskReason(false);
      setReason("");
      router.refresh();
    }
  };

  const onToggle = (on: boolean) => {
    // Taking a surcharge off the bill needs a reason (DL-1424).
    if (!on && (data.surcharge === null || Number(data.surcharge) > 0)) {
      setAskReason(true);
      return;
    }
    void setUrgent(on, null);
  };

  const showCard =
    urgentNotSaved || data.is_urgent || data.can_set_urgent || data.free_delivery || comp !== null;
  if (!showCard) return null;

  return (
    <section className="dof-card" aria-labelledby="dof-job-title">
      <div className="dof-item__top">
        <h2 className="dof-card__title" id="dof-job-title">
          {t("deliveryOffers.job.title")}
        </h2>
        {data.is_urgent ? <Badge tone="danger">{t("deliveryOffers.job.urgentBadge")}</Badge> : null}
      </div>
      {urgentNotSaved && !data.is_urgent ? (
        <p className="dof-errors" role="alert">
          {t("deliveryOffers.entry.urgentNotSaved")}
        </p>
      ) : null}
      {data.can_set_urgent ? (
        <Toggle
          actsAtOnce
          checked={data.is_urgent}
          disabled={urgent.busy}
          label={t("deliveryOffers.job.urgent")}
          hint={
            data.is_urgent
              ? t("deliveryOffers.job.urgentHint")
              : Number(data.workspace_surcharge) > 0
                ? t("deliveryOffers.job.urgentWithCharge", {
                    amount: money(data.workspace_surcharge),
                  })
                : t("deliveryOffers.job.urgentHint")
          }
          onChange={onToggle}
        />
      ) : null}
      {data.surcharge !== null && Number(data.surcharge) > 0 ? (
        <p className="dof-muted">
          {t("deliveryOffers.job.surchargeOnJob", { amount: money(data.surcharge) })}
        </p>
      ) : null}
      <OffersErrors errors={urgent.errors} />
      {data.free_delivery ? (
        <p className="dof-muted">{t("deliveryOffers.job.freeDelivery")}</p>
      ) : null}

      {comp ? (
        <div className="dof-item">
          <div className="dof-item__top">
            <strong>{t("deliveryOffers.job.compTitle")}</strong>
            <Badge
              tone={
                comp.status === "given" ? "brand" : comp.status === "declined" ? "neutral" : "warn"
              }
            >
              {t(`deliveryOffers.job.status.${comp.status}`)}
            </Badge>
          </div>
          <p className="dof-muted">
            {t("deliveryOffers.job.late", { length: formats.duration(comp.late_minutes) })}
          </p>
          <p className="dof-muted">
            {comp.kind === "points"
              ? t("deliveryOffers.job.compPoints", { points: Number(comp.points ?? 0) })
              : t("deliveryOffers.job.compVoucher", { name: comp.voucher_name ?? "" })}
          </p>
          {comp.status !== "suggested" ? (
            <p className="dof-muted">
              {comp.decided_by_name
                ? t("deliveryOffers.job.givenBy", {
                    status: t(`deliveryOffers.job.status.${comp.status}`),
                    name: comp.decided_by_name,
                  })
                : t("deliveryOffers.job.givenAuto")}
            </p>
          ) : null}
          <OffersErrors errors={decide.errors} />
          {comp.can_decide ? (
            <div className="dof-buttons">
              <Button
                actsAtOnce
                variant="primary"
                disabled={decide.busy}
                onClick={() =>
                  void decide
                    .run(() =>
                      keyedAnswer(
                        actions.decideCompensation,
                        "JobOffersCard.decideCompensation",
                      )({
                        compensationId: comp.id,
                        approve: true,
                        reason: null,
                      }),
                    )
                    .then((ok) => ok && router.refresh())
                }
              >
                {t("deliveryOffers.job.approve")}
              </Button>
              <Button variant="secondary" disabled={decide.busy} onClick={() => setDeclining(true)}>
                {t("deliveryOffers.job.decline")}
              </Button>
            </div>
          ) : null}
        </div>
      ) : null}

      {askReason ? (
        <Dialog
          open
          title={t("deliveryOffers.job.removeReason")}
          onClose={() => setAskReason(false)}
          footer={
            <div className="dof-buttons">
              <Button variant="secondary" onClick={() => setAskReason(false)}>
                {t("deliveryOffers.job.cancel")}
              </Button>
              <Button
                variant="primary"
                disabled={urgent.busy}
                onClick={() => void setUrgent(false, reason)}
              >
                {t("deliveryOffers.settings.save")}
              </Button>
            </div>
          }
        >
          <OffersErrors errors={urgent.errors} />
          <Field label={t("deliveryOffers.job.removeReason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
        </Dialog>
      ) : null}

      {declining && comp ? (
        <Dialog
          open
          title={t("deliveryOffers.job.declineConfirm")}
          onClose={() => setDeclining(false)}
          footer={
            <div className="dof-buttons">
              <Button variant="secondary" onClick={() => setDeclining(false)}>
                {t("deliveryOffers.job.cancel")}
              </Button>
              <Button
                variant="primary"
                disabled={decide.busy}
                onClick={() =>
                  void decide
                    .run(() =>
                      keyedAnswer(
                        actions.decideCompensation,
                        "JobOffersCard.decideCompensation",
                      )({
                        compensationId: comp.id,
                        approve: false,
                        reason: declineReason,
                      }),
                    )
                    .then((ok) => {
                      if (ok) {
                        setDeclining(false);
                        router.refresh();
                      }
                    })
                }
              >
                {t("deliveryOffers.job.declineConfirm")}
              </Button>
            </div>
          }
        >
          <OffersErrors errors={decide.errors} />
          <Field label={t("deliveryOffers.job.declineReason")} required>
            <Input
              value={declineReason}
              maxLength={300}
              onChange={(e) => setDeclineReason(e.target.value)}
            />
          </Field>
        </Dialog>
      ) : null}
    </section>
  );
}
