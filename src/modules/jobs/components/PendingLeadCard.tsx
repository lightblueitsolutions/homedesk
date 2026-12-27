"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useState } from "react";
import { Phone } from "lucide-react";
import { ActionButton, Badge, Button, Dialog, Icon, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import { isMapLink } from "@/modules/customers/lib/mapLink";
import { formatDialNumber, telHref } from "../dial";
import {
  PENDING_URGENT_MINUTES,
  type BoardJob,
  type CancelCategory,
  type JobsErrorKey,
  type JobsResult,
} from "../model";
import { LiveTimer, useServerNow } from "./LiveTimer";
import { ErrorList } from "./ErrorList";

export interface PendingLeadActions {
  cancel: WithKey<
    (input: {
      jobId: string;
      categoryId: string;
      text: string | null;
    }) => Promise<JobsResult<"requested" | "cancelled">>
  >;
  setLocation: WithKey<
    (input: { jobId: string; kind: "map_link"; link: string }) => Promise<JobsResult>
  >;
}

/**
 * One pending lead on the workspace board's lead strip (Ibrahim, 23 Nov; strip from DL-2120): who it is for, how long it has waited,
 * and the number in large print to dial from any phone while looking at this screen (on a phone,
 * tapping it dials). From here the lead is accepted, cancelled with one of the company's reasons
 * and an explanation, or given its Google Maps link during the call (DL-321).
 */
export function PendingLeadCard({
  job,
  rank,
  workspaceName,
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
  /** The workspace the lead waits in, shown as a small chip. */
  workspaceName?: string;
  countryCode: string;
  canConfirm: boolean;
  canCancel: boolean;
  categories: CancelCategory[];
  /** Return the save, so the button stays busy until it is done (standard 8.1 section 25.4). */
  onConfirm: () => Promise<unknown> | void;
  onChanged: (notice: string) => void;
  actions: PendingLeadActions;
}) {
  const formats = useFormats();
  const now = useServerNow();
  const urgent = now - new Date(job.entered_at).getTime() > PENDING_URGENT_MINUTES * 60_000;
  const [dialog, setDialog] = useState<"cancel" | "location" | null>(null);
  const name = job.is_number_pending ? t("jobs.card.numberPending") : (job.customer_name ?? "");
  const mobile = job.customer_mobile;
  return (
    <li className="jobs-lead" data-urgent={urgent ? "true" : undefined}>
      {/* A slim chip on the board's lead strip (DL-2120): the big waiting timer first, then who it is
          and the number to call, then the three actions. Nothing the old card showed is dropped. */}
      <div className="jobs-lead__inner">
        <div className="jobs-lead__top">
          <LiveTimer
            since={job.entered_at}
            label={t("jobs.card.waiting")}
            className="jobs-timer jobs-timer--big"
          />
          <div className="jobs-lead__body">
            <div className="jobs-lead__head">
              <span className="jobs-lead__rank" aria-label={t("jobs.home.priority", { rank })}>
                {rank}
              </span>
              <Link href={`/jobs/${job.id}`} className="jobs-number">
                {job.job_number}
              </Link>
              <span className="jobs-lead__name">{name}</span>
            </div>
            {mobile ? (
              <a
                className="jobs-dial hd-focusable"
                href={telHref(mobile, countryCode)}
                aria-label={t("jobs.home.dial", { name, number: formatDialNumber(mobile) })}
              >
                <Phone size={16} aria-hidden="true" />
                <span className="jobs-dial__number">{formatDialNumber(mobile)}</span>
              </a>
            ) : null}
          </div>
        </div>
        <p className="jobs-lead__needs">{job.needs_text}</p>
        <div className="jobs-lead__meta">
          {workspaceName ? <span className="jobs-lead__ws">{workspaceName}</span> : null}
          <Badge tone={job.location_kind === "map_link" ? "brand" : "neutral"} dot={false}>
            {t(`jobs.locationKind.${job.location_kind}`)}
          </Badge>
          <span className="jobs-muted">
            {t("jobs.card.enteredAt", {
              time: formats.time(job.entered_at),
            })}
          </span>
          {job.holder_name ? (
            <span className="jobs-muted">
              {t("jobs.card.forPerson", { name: job.holder_name })}
            </span>
          ) : null}
        </div>
        {canConfirm || canCancel ? (
          <div className="jobs-lead__buttons">
            {canConfirm ? (
              <ActionButton
                variant="primary"
                icon={<Icon name="check" size={16} />}
                onAction={onConfirm}
                busyLabel={t("jobs.home.confirming")}
                doneLabel={false}
              >
                {t("jobs.home.confirm")}
              </ActionButton>
            ) : null}
            {canConfirm && job.location_kind !== "map_link" ? (
              <Button variant="secondary" onClick={() => setDialog("location")}>
                {t("jobs.home.addLocation")}
              </Button>
            ) : null}
            {canCancel ? (
              <Button variant="ghost" onClick={() => setDialog("cancel")}>
                {t("jobs.home.cancelLead")}
              </Button>
            ) : null}
          </div>
        ) : null}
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
    const r = await keyedAnswer(
      cancel,
      "CancelDialog.cancel",
    )({ jobId, categoryId, text: text.trim() || null });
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
          <ActionButton
            variant="danger"
            busy={busy}
            disabled={!categoryId || textMissing}
            onAction={save}
            doneLabel={false}
          >
            {t("jobs.cancel.save")}
          </ActionButton>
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
    const r = await keyedAnswer(
      save,
      "LocationDialog.save",
    )({ jobId, kind: "map_link", link: link.trim() });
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
          <ActionButton
            variant="primary"
            busy={busy}
            disabled={!valid}
            onAction={send}
            doneLabel={false}
          >
            {t("jobs.leadLocation.save")}
          </ActionButton>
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
