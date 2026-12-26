"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Button, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { MembershipErrorKey, MembershipResult, MembershipsForJob } from "../model";
import { MembershipErrors, newKey } from "./Feedback";
import "./memberships.css";

/**
 * The job sheet's membership visit (section 6.2): once the job is Completed, one visit of a package
 * that covers it is used (the package ending first, unless the person picks another); it can be
 * given back with a reason.
 */
export function VisitJobCard({
  jobId,
  data,
  visit,
}: {
  jobId: string;
  data: MembershipsForJob;
  visit: (input: unknown) => Promise<MembershipResult<unknown>>;
}) {
  const router = useRouter();
  const [pick, setPick] = useState("");
  const [giving, setGiving] = useState(false);
  const [reason, setReason] = useState("");
  const [key, setKey] = useState(newKey);
  const [errors, setErrors] = useState<MembershipErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const run = async (input: Record<string, unknown>) => {
    setBusy(true);
    const r = await visit({ jobId, requestKey: key, ...input });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setKey(newKey());
    setGiving(false);
    setReason("");
    router.refresh();
  };
  const left = (m: MembershipsForJob["covering"][number]) =>
    m.visits_left === null
      ? m.name
      : `${m.name} · ${t("memberships.card.ofVisits", { left: String(m.visits_left), all: String(m.visits ?? 0) })}`;
  return (
    <section className="mbr-panel" aria-labelledby="mbr-job-title">
      <h2 id="mbr-job-title" className="mbr-title">
        {t("memberships.job.title")}
      </h2>
      {data.on_job ? (
        <>
          <p>{t("memberships.job.used", { name: data.on_job.name })}</p>
          {data.may_change ? (
            giving ? (
              <form
                className="mbr-form"
                aria-label={t("memberships.job.giveBack")}
                onSubmit={(e) => {
                  e.preventDefault();
                  if (!reason.trim()) return setErrors(["reason_required"]);
                  void run({ give: true, reason });
                }}
              >
                <Field label={t("memberships.common.reason")}>
                  <Input
                    maxLength={300}
                    value={reason}
                    onChange={(e) => setReason(e.target.value)}
                  />
                </Field>
                <div className="mbr-actions">
                  <Button type="submit" variant="primary" size="sm" disabled={busy}>
                    {t("memberships.job.giveBack")}
                  </Button>
                  <Button variant="ghost" size="sm" onClick={() => setGiving(false)}>
                    {t("memberships.common.cancel")}
                  </Button>
                </div>
              </form>
            ) : (
              <div className="mbr-actions">
                <Button variant="ghost" size="sm" onClick={() => setGiving(true)}>
                  {t("memberships.job.giveBack")}
                </Button>
              </div>
            )
          ) : null}
        </>
      ) : !data.is_completed ? (
        <p className="mbr-muted">{t("memberships.job.whenCompleted")}</p>
      ) : data.may_change ? (
        <div className="mbr-form">
          {data.covering.length > 1 ? (
            <Field label={t("memberships.job.which")}>
              <Select
                value={pick}
                onChange={(e) => setPick(e.target.value)}
                options={[
                  { value: "", label: t("memberships.job.endingFirst") },
                  ...data.covering.map((m) => ({ value: m.id, label: left(m) })),
                ]}
              />
            </Field>
          ) : (
            <p className="mbr-muted">{data.covering[0] ? left(data.covering[0]) : null}</p>
          )}
          <div className="mbr-actions">
            <Button
              actsAtOnce
              variant="primary"
              size="sm"
              disabled={busy}
              onClick={() => void run(pick ? { membershipId: pick } : {})}
            >
              {t("memberships.job.use")}
            </Button>
          </div>
        </div>
      ) : (
        <p className="mbr-muted">{t("memberships.job.covered")}</p>
      )}
      <MembershipErrors errors={errors} />
    </section>
  );
}
