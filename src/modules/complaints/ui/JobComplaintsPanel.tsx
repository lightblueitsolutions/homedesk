"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { Button, Card, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { ComplaintErrorKey, ComplaintsResult, JobComplaintsPanelData } from "../model";
import { StatusBadge } from "./ComplaintBadges";
import { ComplaintsErrors } from "./ComplaintsErrors";
import "./complaints.css";

/**
 * On a job sheet (Phase 3 section 10): which job a redo visit repeats and why, the job's redo visits
 * and complaints, "Make a complaint", and "Make a redo visit" for a completed job (reason required).
 */
export function JobComplaintsPanel({
  data,
  createRedo,
}: {
  data: JobComplaintsPanelData;
  createRedo: WithKey<
    (jobId: string, reason: string) => Promise<ComplaintsResult<{ id: string; job_number: string }>>
  >;
}) {
  const router = useRouter();
  const [reason, setReason] = useState("");
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<ComplaintErrorKey[]>([]);
  const openRedo = data.redos.find((r) => r.is_open);

  const nothing =
    !data.can_manage && !data.redo_of && data.redos.length === 0 && data.complaints.length === 0;
  if (nothing) return null;

  const save = async () => {
    setBusy(true);
    setErrors([]);
    const r = await keyedAnswer(createRedo, "JobComplaintsPanel.createRedo")(data.job_id, reason);
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    router.push(`/jobs/${r.data.id}`);
  };

  return (
    <Card title={t("complaints.panel.title")}>
      <div className="cmp-detail">
        {data.redo_of ? (
          <p className="cmp-notice">
            {t("complaints.panel.redoOf", { reason: data.redo_reason ?? "" })}{" "}
            <Link className="cmp-link" href={`/jobs/${data.redo_of.id}`}>
              {data.redo_of.job_number}
            </Link>
          </p>
        ) : null}
        {data.redos.length ? (
          <div>
            <h2 className="cmp-h2">{t("complaints.panel.redoVisits")}</h2>
            <ul className="cmp-rows">
              {data.redos.map((r) => (
                <li key={r.id}>
                  <Link className="cmp-link" href={`/jobs/${r.id}`}>
                    {r.job_number}
                  </Link>{" "}
                  <span className="cmp-muted">
                    {r.is_open ? t("complaints.panel.redoOpen") : t("complaints.panel.redoDone")}
                  </span>
                </li>
              ))}
            </ul>
          </div>
        ) : null}
        {data.complaints.length ? (
          <div>
            <h2 className="cmp-h2">{t("complaints.panel.complaints")}</h2>
            <ul className="cmp-rows">
              {data.complaints.map((c) => (
                <li key={c.id} className="cmp-card__top">
                  <Link className="cmp-link" href={`/complaints/${c.id}`}>
                    {c.complaint_number}
                  </Link>
                  <StatusBadge status={c.status} />
                </li>
              ))}
            </ul>
          </div>
        ) : null}
        {data.can_manage ? (
          <div className="cmp-actions cmp-actions--start">
            <Link className="cmp-button-link" href={`/complaints/new?job=${data.job_id}`}>
              {t("complaints.panel.makeComplaint")}
            </Link>
            {data.can_redo && !openRedo ? (
              <Button variant="secondary" onClick={() => setOpen((o) => !o)}>
                {t("complaints.panel.makeRedo")}
              </Button>
            ) : null}
          </div>
        ) : null}
        {open && data.can_redo && !openRedo ? (
          <div className="cmp-detail">
            <Field
              label={t("complaints.panel.redoReason")}
              hint={t("complaints.panel.redoHint")}
              required
            >
              <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
            </Field>
            <ComplaintsErrors errors={errors} />
            <div className="cmp-actions cmp-actions--start">
              <Button
                variant="primary"
                disabled={busy || !reason.trim()}
                onClick={() => void save()}
              >
                {busy ? t("complaints.common.saving") : t("complaints.panel.saveRedo")}
              </Button>
              <Button variant="ghost" onClick={() => setOpen(false)}>
                {t("complaints.common.cancel")}
              </Button>
            </div>
          </div>
        ) : null}
      </div>
    </Card>
  );
}
