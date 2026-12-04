"use client";

import Link from "next/link";
import { useState } from "react";
import { Phone } from "lucide-react";
import { Badge, Button, Dialog, Icon, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatClockTime } from "@/core/dates";
import { Field } from "@/modules/customers/components/Field";
import { isMapLink } from "@/modules/customers/lib/mapLink";
import {
  PENDING_URGENT_MINUTES,
  formatDialNumber,
  telHref,
  type BoardJob,
  type CancelCategory,
  type JobsErrorKey,
  type JobsResult,
} from "../model";
import { LiveTimer, useServerNow } from "./LiveTimer";
import { ErrorList } from "./ErrorList";

export interface PendingLeadActions {
  cancel: (input: {
    jobId: string;
    categoryId: string;
    text: string | null;
  }) => Promise<JobsResult<"requested" | "cancelled">>;
  setLocation: (input: { jobId: string; kind: "map_link"; link: string }) => Promise<JobsResult>;
}

/**
 * One pending lead on the workspace home (Ibrahim, 23 Nov): who it is for, how long it has waited,
 * and the number in large print to dial from any phone while looking at this screen (on a phone,
 * tapping it dials). From here the lead is accepted, cancelled with one of the company's reasons
 * and an explanation, or given its Google Maps link during the call (DL-321).
 */
export function PendingLeadCard({
  job,
  rank,
  workspaceName,
  timeZone,
  countryCode,
  canConfirm,
  canCancel,
  categories,
  onConfirm,
  onChanged,
  actions,
}: {
  job: BoardJob;
  rank: number;
  /** Shown beside the name where leads of several workspaces share one list (the home page). */
  workspaceName?: string;
  timeZone: string;
  countryCode: string;
  canConfirm: boolean;
  canCancel: boolean;
  categories: CancelCategory[];
  onConfirm: () => void;
  onChanged: (notice: string) => void;
  actions: PendingLeadActions;
}) {
  const now = useServerNow();
  const urgent = now - new Date(job.entered_at).getTime() > PENDING_URGENT_MINUTES * 60_000;
  const [dialog, setDialog] = useState<"cancel" | "location" | null>(null);
  const name = job.is_number_pending ? t("jobs.card.numberPending") : (job.customer_name ?? "");
  const mobile = job.customer_mobile;
  return (
    <li className="jobs-lead" data-urgent={urgent ? "true" : undefined}>
      <div className="jobs-lead__rank" aria-label={t("jobs.home.priority", { rank })}>
        {rank}
      </div>
      <div className="jobs-lead__body">
        <div className="jobs-lead__head">
          <Link href={`/jobs/${job.id}`} className="jobs-number">
            {job.job_number}
          </Link>
          <span className="jobs-lead__name">{name}</span>
          {workspaceName ? (
            <Badge tone="neutral" dot={false}>
              {workspaceName}
            </Badge>
          ) : null}
        </div>
        {job.holder_name ? (
          <p className="jobs-muted">{t("jobs.card.forPerson", { name: job.holder_name })}</p>
        ) : null}
        {mobile ? (
          <a
            className="jobs-dial hd-focusable"
            href={telHref(mobile, countryCode)}
            aria-label={t("jobs.home.dial", { name, number: formatDialNumber(mobile) })}
          >
            <Phone size={20} aria-hidden="true" />
            <span className="jobs-dial__number">{formatDialNumber(mobile)}</span>
          </a>
        ) : null}
        <p className="jobs-lead__needs">{job.needs_text}</p>
        <div className="jobs-card__tags">
          <Badge tone={job.location_kind === "map_link" ? "brand" : "neutral"} dot={false}>
            {t(`jobs.locationKind.${job.location_kind}`)}
          </Badge>
          <span className="jobs-muted" suppressHydrationWarning>
            {t("jobs.card.enteredAt", {
              time: formatClockTime(new Date(job.entered_at), timeZone),
            })}
          </span>
        </div>
      </div>
      <div className="jobs-lead__side">
        <LiveTimer
          since={job.entered_at}
          label={t("jobs.card.waiting")}
          className="jobs-timer jobs-timer--big"
        />
        <div className="jobs-lead__buttons">
          {canConfirm ? (
            <Button variant="primary" icon={<Icon name="check" size={16} />} onClick={onConfirm}>
              {t("jobs.home.confirm")}
            </Button>
          ) : null}
          {canConfirm && job.location_kind !== "map_link" ? (
            <Button variant="secondary" onClick={() => setDialog("location")}>
              {t("jobs.home.addLocation")}
            </Button>
          ) : null}
          {canCancel ? (
            <Button variant="danger" onClick={() => setDialog("cancel")}>
              {t("jobs.home.cancelLead")}
            </Button>
          ) : null}
        </div>
      </div>
      {dialog === "cancel" ? (
        <CancelDialog
          jobId={job.id}
          jobNumber={job.job_number}
          categories={categories}
          onClose={() => setDialog(null)}
          onDone={(outcome) => {
            setDialog(null);
            onChanged(
              t(outcome === "requested" ? "jobs.home.cancelRequested" : "jobs.home.cancelled", {
                number: job.job_number,
              }),
            );
          }}
          cancel={actions.cancel}
        />
      ) : null}
      {dialog === "location" ? (
        <LocationDialog
          jobId={job.id}
          jobNumber={job.job_number}
          onClose={() => setDialog(null)}
          onDone={() => {
            setDialog(null);
            onChanged(t("jobs.home.locationSaved", { number: job.job_number }));
          }}
          save={actions.setLocation}
        />
      ) : null}
    </li>
  );
}

/** Cancel with one of the company's reasons and an explanation (DL-322). */
export function CancelDialog({
  jobId,
  jobNumber,
  categories,
  onClose,
  onDone,
  cancel,
}: {
  jobId: string;
  jobNumber: string;
  categories: CancelCategory[];
  onClose: () => void;
  onDone: (outcome: "requested" | "cancelled") => void;
  cancel: PendingLeadActions["cancel"];
}) {
  const active = categories.filter((c) => c.is_active);
  const [categoryId, setCategoryId] = useState(active[0]?.id ?? "");
  const [text, setText] = useState("");
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const category = active.find((c) => c.id === categoryId);
  const textMissing = !!category?.is_text_required && !text.trim();
  const save = async () => {
    setBusy(true);
    setErrors([]);
    const r = await cancel({ jobId, categoryId, text: text.trim() || null });
    setBusy(false);
    if (r.ok) onDone(r.data);
    else setErrors(r.errors);
  };
  return (
    <Dialog
      open
      title={t("jobs.cancel.title", { number: jobNumber })}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("jobs.cancel.keep")}
          </Button>
          <Button
            variant="danger"
            disabled={busy || !categoryId || textMissing}
            onClick={() => void save()}
          >
            {t("jobs.cancel.save")}
          </Button>
        </div>
      }
    >
      <div className="app-stack">
        <Field label={t("jobs.cancel.category")} required>
          <Select
            value={categoryId}
            onChange={(e) => setCategoryId(e.target.value)}
            options={active.map((c) => ({ value: c.id, label: c.name }))}
          />
        </Field>
        <Field
          label={t("jobs.cancel.explanation")}
          required={!!category?.is_text_required}
          hint={
            category?.is_text_required
              ? t("jobs.cancel.explanationRequired")
              : t("jobs.cancel.explanationOptional")
          }
        >
          <textarea
            className="cust-textarea"
            rows={3}
            maxLength={300}
            value={text}
            onChange={(e) => setText(e.target.value)}
          />
        </Field>
        <ErrorList errors={errors} />
      </div>
    </Dialog>
  );
}

/** The Google Maps link the customer shares during the call, before the lead is accepted. */
function LocationDialog({
  jobId,
  jobNumber,
  onClose,
  onDone,
  save,
}: {
  jobId: string;
  jobNumber: string;
  onClose: () => void;
  onDone: () => void;
  save: PendingLeadActions["setLocation"];
}) {
  const [link, setLink] = useState("");
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const valid = isMapLink(link.trim());
  const send = async () => {
    setBusy(true);
    setErrors([]);
    const r = await save({ jobId, kind: "map_link", link: link.trim() });
    setBusy(false);
    if (r.ok) onDone();
    else setErrors(r.errors);
  };
  return (
    <Dialog
      open
      title={t("jobs.leadLocation.title", { number: jobNumber })}
      description={t("jobs.leadLocation.hint")}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("jobs.leadLocation.close")}
          </Button>
          <Button variant="primary" disabled={busy || !valid} onClick={() => void send()}>
            {t("jobs.leadLocation.save")}
          </Button>
        </div>
      }
    >
      <div className="app-stack">
        <Field
          label={t("jobs.entry.locationLink")}
          required
          error={link.trim() && !valid ? t("jobs.errors.location_link_invalid") : undefined}
        >
          <Input
            value={link}
            type="url"
            inputMode="url"
            autoFocus
            maxLength={2000}
            onChange={(e) => setLink(e.target.value)}
          />
        </Field>
        <ErrorList errors={errors} />
      </div>
    </Dialog>
  );
}
