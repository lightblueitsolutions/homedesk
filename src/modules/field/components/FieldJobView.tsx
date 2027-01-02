"use client";
import { keyed, type WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { laterWindow } from "@/core/ui/later";
import type { JobSheetActions, SheetCollect } from "@/modules/jobs/components/sheet-actions";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { whatsAppDigits } from "@/core/phone";
import {
  ActionButton,
  Badge,
  Button,
  Dialog,
  Field,
  ReservedImage,
  toast,
  useRefreshAndWait,
} from "@/core/ui";
import { CustomField, fillFirst, useNeededFields } from "@/modules/jobs/components/CustomField";
import { missingFields, type Sheet } from "@/modules/jobs/model";
import { showExtraCharge, type JobExtras } from "@/modules/jobs/extras";
import { FlagChips } from "@/modules/customers/components/FlagChips";
import { OrderTimers, ServerClock } from "@/modules/jobs/components/LiveTimer";
import {
  mainAction,
  jobMapsUrl,
  shouldSendPoint,
  SEND_STILL_MS,
  telUrl,
  trackingMessage,
  whatsappUrl,
  type FieldErrorKey,
  type FieldJobData,
} from "../model";
import { photoWaits, sendWaiting } from "@/modules/offline/sync";
import { fitPhoto } from "@/core/files/fit-photo";
import { postField } from "./client";
import {
  metaOf,
  ORDER_PHOTO_MAX,
  savePhotoDetail,
  uploadDirect,
  type FileMeta,
  type TicketResult,
} from "@/modules/jobs/direct-upload";
import "./field.css";

// The window that takes the money comes after the page (DL-6240).
const CollectDialog = laterWindow(() =>
  import("@/modules/money/components/CollectDialog").then((m) => m.CollectDialog),
);

/**
 * The field job view (Phase 1 section 8.1; Playbook 12.4). Everything the field person needs on
 * one phone screen, phone and maps in one tap, and ONE main action pinned at the bottom: Start
 * job / Deliver this order, then Complete. While the job is in progress the phone shares its
 * location (only the tracked person's phone, only then) and keeps the screen awake.
 */
export function FieldJobView({
  job,
  serverTime,
  countryCode,
  fileUrls,
  prepareProof,
  abandonProof,
  uploads,
  checklist,
  notes,
  extras = null,
  collect,
  money = { bill: false, tip: false },
  details,
}: {
  /** What this person may open on the order's sheet: its bill, and recording a tip (DL-6239). */
  money?: { bill: boolean; tip: boolean };
  /** The customer's flags, and whether they already pay for the delivery (DL-5903, DL-5906). */
  extras?: JobExtras | null;
  notes?: ReactNode;
  job: FieldJobData;
  serverTime: string;
  countryCode: string;
  fileUrls: Record<string, string>;
  /** Records the proof photo and returns a one-time upload ticket (the phone then sends it). */
  prepareProof: WithKey<(meta: FileMeta) => Promise<TicketResult>>;
  abandonProof: WithKey<(attachmentId: string) => Promise<unknown>>;
  /** The order photo or file the workspace asks for (P1-M8, DL-400). */
  uploads?: ReactNode;
  checklist?: ReactNode;
  /**
   * Pay on delivery (DL-856): Complete opens "Collect payment and complete", where the person
   * enters the bill if it is missing and takes the money in one or more modes, in one save.
   */
  collect?: SheetCollect | null;
  /** The company's own details on this order that a stage needs, to fill on the phone. */
  details?: {
    sheet: Pick<Sheet, "stages" | "fields" | "can_edit">;
    setValue: JobSheetActions["setValue"];
    prepareUpload: JobSheetActions["prepareUpload"];
  } | null;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [, refreshAndWait] = useRefreshAndWait();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<FieldErrorKey | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [link, setLink] = useState<string | null>(null);
  const [confirming, setConfirming] = useState(false);
  const [collecting, setCollecting] = useState(false);
  // A van already out on another job: Start needs a reason, which is logged (re-review B3).
  const [clashOpen, setClashOpen] = useState(false);
  const [clashReason, setClashReason] = useState("");
  const noteKey = `hd.field.proofNote.${job.id}`;
  const [note, setNote] = useState(() => {
    // Never lose what was typed (Playbook 12.4 item 5): the proof note survives a reload.
    try {
      return typeof window === "undefined" ? "" : (sessionStorage.getItem(noteKey) ?? "");
    } catch {
      return "";
    }
  });
  const fileInput = useRef<HTMLInputElement>(null);
  const [isPhotoWaiting, setPhotoWaiting] = useState(false);
  useEffect(() => {
    let isHere = true;
    void photoWaits(job.id).then((yes) => isHere && setPhotoWaiting(yes));
    return () => {
      isHere = false;
    };
    // The order is read again after every send, so the note goes when the photo has gone.
  }, [job]);
  const tracking = useLocationSharing(job.id, job.can.record_location, () => router.refresh());
  useWakeLock(job.can.record_location);

  const keepNote = (v: string) => {
    setNote(v);
    try {
      sessionStorage.setItem(noteKey, v);
    } catch {
      /* storage blocked */
    }
  };

  const run = async (
    action: "start" | "complete" | "tracking_link",
    extra: Record<string, unknown> = {},
  ) => {
    setBusy(true);
    setError(null);
    setNotice(null);
    const r = await postField<{
      url?: string;
      whatsappNumber?: string | null;
      message?: string | null;
    }>(action, {
      jobId: job.id,
      ...extra,
    });
    setBusy(false);
    if (!r.ok) {
      setError(r.error);
      return null;
    }
    return r.data;
  };

  // The empty details a stage still needs, and the ones that just stopped a step (marked on their
  // boxes). A detail the company hides from field staff is not listed: the office fills it.
  const { needed, need } = useNeededFields();
  const missingFor = (tag: string) => {
    const stage = details?.sheet.stages.find((s) => s.tag === tag);
    return details && stage ? missingFields(details.sheet, stage.id) : [];
  };
  const askFor = (missing: Sheet["fields"]) => {
    toast.error(missing.length ? fillFirst(missing) : t("field.job.officeDetail"));
    need(missing);
  };
  const refused = (key: FieldErrorKey, tag: string) =>
    key === "fields_missing" ? askFor(missingFor(tag)) : setError(key);
  const saveDetail = async (save: () => ReturnType<JobSheetActions["setValue"]>) => {
    setBusy(true);
    const r = await save().catch(() => ({ ok: false as const, errors: ["failed" as const] }));
    if (r.ok) await refreshAndWait();
    else toast.error(r.errors.map((e) => t(`jobs.errors.${e}`)).join(" "));
    setBusy(false);
    return r.ok;
  };

  const start = async () => {
    setBusy(true);
    setError(null);
    setNotice(null);
    const r = await postField("start", { jobId: job.id });
    if (r.ok) {
      // The big button keeps saying "Working…" until the next step shows (8.1 section 25.4).
      await refreshAndWait();
      setBusy(false);
      return;
    }
    setBusy(false);
    // A busy van opens the reason dialog instead of a plain error.
    if (r.error === "vehicle_clash") setClashOpen(true);
    else refused(r.error, "in_progress");
  };
  const startAnyway = async () => {
    if (await run("start", { clashReason: clashReason.trim() })) {
      setBusy(true);
      await refreshAndWait();
      setBusy(false);
      setClashOpen(false);
      setClashReason("");
    }
  };
  const complete = async () => {
    const done = await run("complete", { proofNote: note.trim() || null });
    if (done) {
      try {
        sessionStorage.removeItem(noteKey);
      } catch {
        /* storage blocked */
      }
      setBusy(true);
      await refreshAndWait();
      setBusy(false);
      setConfirming(false);
    }
  };
  const copyLink = async () => {
    if (!link) return;
    try {
      await navigator.clipboard.writeText(link);
      toast.success(t("field.dispatch.copied"));
    } catch {
      /* the link stays on screen to copy by hand */
    }
  };
  const sendLink = async () => {
    setLink(null);
    const d = await run("tracking_link");
    if (!d?.url) return;
    const text = trackingMessage(
      d.message ?? null,
      d.url,
      `${t("field.tracking.title")}: {tracking link}`,
    );
    const wa = whatsappUrl(d.whatsappNumber ?? null, text);
    // Without a WhatsApp number the link itself is given, to copy and send another way (DL-6238).
    if (!wa) return setLink(d.url);
    setNotice(t("field.job.linkSent"));
    window.location.href = wa;
  };
  const addProof = async (taken: File | undefined) => {
    if (!taken) return;
    setBusy(true);
    setError(null);
    const file = await fitPhoto(taken);
    const r = await uploadDirect(
      prepareProof,
      abandonProof,
      metaOf(job.id, file, "proof_of_delivery"),
      file,
    ).catch(() => ({ ok: false as const, errors: ["failed" as const] }));
    if (fileInput.current) fileInput.current.value = "";
    if (!r.ok) {
      setBusy(false);
      // Only an answer that did not come is about the connection; any other one says why (DL-6230).
      if (r.errors.every((e) => e === "failed")) setError("failed");
      else toast.error(r.errors.map((e) => t(`jobs.errors.${e}`)).join(" "));
      return;
    }
    await refreshAndWait();
    setBusy(false);
    setNotice(t("field.job.proofAdded"));
  };

  const isProduct = job.workspace.type === "product_delivery";
  // Something to collect or an invoice to enter: Complete opens the collect window (DL-856).
  const moneyDue = Boolean(
    collect && (Number(collect.payment.balance_due) > 0 || collect.payment.needs_invoice),
  );
  // With the collect window the invoice and the money are asked there, not listed as blockers.
  const blockers = collect
    ? job.completion_blockers.filter((b) => b !== "invoice_missing" && b !== "balance_due")
    : job.completion_blockers;
  const main = mainAction(job);
  const missingAtEnd = missingFor("completed");
  const toFill = details?.sheet.fields ?? [];
  // Complete never opens a window that is bound to be refused: the empty detail comes first.
  const finish = async () => {
    // A photo taken without a connection goes first, the finish step after it (DL-6217).
    if (isPhotoWaiting) {
      setBusy(true);
      const sent = await sendWaiting({ prepare: prepareProof, abandon: abandonProof }).catch(
        () => null,
      );
      const stays = await photoWaits(job.id);
      setPhotoWaiting(stays);
      await refreshAndWait();
      setBusy(false);
      // Only a photo the order cannot do without keeps the finish step closed.
      const isNeeded =
        blockers.includes("proof_needed") && job.workspace.proof_of_delivery !== "photo_or_note";
      if (stays && isNeeded)
        return setError(
          sent?.stoppedBy === "company_read_only" ? "company_read_only" : "photo_waiting",
        );
      setError(null);
    }
    if (!blockers.includes("fields_missing"))
      return moneyDue ? setCollecting(true) : setConfirming(true);
    askFor(missingAtEnd);
    // The office may have filled it since this page opened: the next tap then goes through.
    void refreshAndWait();
  };
  const call = telUrl(countryCode, job.customer?.mobile ?? null);
  const wa = whatsappUrl(whatsAppDigits(job.customer?.mobile ?? null, countryCode), null);
  const maps = jobMapsUrl(job.address, job.location_link);
  // A photo whose sending broke off has no picture and keeps no place: it is sent again (DL-6216).
  const photos = job.files.filter((f) => f.purpose === "job_photo" && !f.is_lost);
  const proofs = job.files.filter(
    (f) => f.purpose === "proof_of_delivery" && f.has_arrived !== false,
  );

  return (
    <ServerClock serverTime={serverTime}>
      <div className="field-job">
        <Link href="/field" className="field-back">
          {t("field.job.back")}
        </Link>
        <div className="field-job__head">
          <h1 className="field-title">{t("field.job.title", { number: job.job_number })}</h1>
          {job.stage ? (
            <Badge tone={job.stage.tag === "in_progress" ? "brand" : "neutral"}>
              {job.stage.name}
            </Badge>
          ) : null}
        </div>
        <p className="field-hint">
          {job.workspace.name} · {t("field.job.requested")} {formats.day(job.requested_on)}
          {job.requested_window ? ` · ${job.requested_window}` : ""}
        </p>
        <div className="field-card__timers">
          <OrderTimers
            enteredAt={job.entered_at}
            stageChangedAt={job.stage_changed_at}
            endedAt={job.completed_at ?? job.cancelled_at}
          />
        </div>

        {job.completed_at ? (
          <p className="field-note field-note--ok">{t("field.job.done")}</p>
        ) : null}
        {job.cancelled_at ? (
          <p className="field-note field-note--warn">{t("field.job.cancelled")}</p>
        ) : null}
        {job.cancel_requested ? (
          <p className="field-note field-note--warn">{t("field.job.cancelRequested")}</p>
        ) : null}
        {extras?.flags.length ? <FlagChips flags={extras.flags} /> : null}
        {showExtraCharge(job.external_driver, extras) ? (
          <p className="field-note field-note--warn">{t("field.job.externalDriver")}</p>
        ) : null}
        {job.trip_count > 1 ? (
          <p className="field-hint">{t("field.job.trip", { count: job.trip_count })}</p>
        ) : null}

        {error ? (
          <p className="field-note field-note--error" role="alert">
            {t(`field.errors.${error}`)}
          </p>
        ) : null}
        {notice ? (
          <p className="field-note field-note--ok" role="status">
            {notice}
          </p>
        ) : null}

        <section className="field-section" aria-labelledby="fj-customer">
          <h2 id="fj-customer" className="field-section__title">
            {t("field.job.customer")}
          </h2>
          <p className="field-big">{job.customer?.name}</p>
          {call || wa ? (
            <div className="field-buttons">
              {call ? (
                <a className="field-button" href={call}>
                  {t("field.job.call")}
                </a>
              ) : null}
              {wa ? (
                <a className="field-button" href={wa} target="_blank" rel="noopener noreferrer">
                  {t("field.job.whatsapp")}
                </a>
              ) : null}
            </div>
          ) : (
            <p className="field-hint">
              {/* No number at all is not the same as a number the company keeps back (DL-6238). */}
              {t(job.contact_sharing ? "field.job.numberMissing" : "field.job.numberHidden")}
            </p>
          )}
        </section>

        <section className="field-section" aria-labelledby="fj-address">
          <h2 id="fj-address" className="field-section__title">
            {t("field.job.address")}
          </h2>
          {job.address ? (
            <>
              <p className="field-text">
                {[job.address.address_text, job.address.landmark, job.address.pin_code]
                  .filter(Boolean)
                  .join(", ")}
              </p>
              {maps ? (
                <div className="field-buttons">
                  <a className="field-button" href={maps} target="_blank" rel="noopener noreferrer">
                    {t("field.job.openMaps")}
                  </a>
                </div>
              ) : null}
            </>
          ) : maps ? (
            <div className="field-buttons">
              <a className="field-button" href={maps} target="_blank" rel="noopener noreferrer">
                {t("field.job.openMaps")}
              </a>
            </div>
          ) : (
            <p className="field-text">{t("field.job.atBranch")}</p>
          )}
        </section>

        <section className="field-section" aria-labelledby="fj-needs">
          <h2 id="fj-needs" className="field-section__title">
            {t("field.job.needs")}
          </h2>
          <p className="field-text field-text--pre">{job.needs_text}</p>
          {photos.length ? (
            <div className="field-photos" aria-label={t("field.job.photos")}>
              {photos.map((p, i) =>
                fileUrls[p.storage_path] ? (
                  <a
                    key={p.id}
                    href={fileUrls[p.storage_path]}
                    target="_blank"
                    rel="noopener noreferrer"
                  >
                    <ReservedImage
                      src={fileUrls[p.storage_path]!}
                      alt={t("field.job.photo", { n: i + 1 })}
                      aspectRatio={1}
                    />
                    <span aria-hidden="true">{i + 1}</span>
                  </a>
                ) : null,
              )}
            </div>
          ) : null}
        </section>

        {job.team.length > 1 ? (
          <section className="field-section" aria-labelledby="fj-team">
            <h2 id="fj-team" className="field-section__title">
              {t("field.job.team")}
            </h2>
            <ul className="field-plain-list">
              {job.team.map((m) => (
                <li key={m.name + m.role}>
                  {m.name}
                  {m.is_lead_worker
                    ? ` · ${t("field.job.lead")}`
                    : m.role === "accompanying"
                      ? ` · ${t("field.job.accompanying")}`
                      : ""}
                </li>
              ))}
            </ul>
          </section>
        ) : null}

        {job.can.record_location ? (
          <section className="field-section field-section--live" aria-live="polite">
            <p className="field-text">
              {tracking === "denied"
                ? t("field.job.trackingDenied")
                : tracking === "on"
                  ? t("field.job.tracking")
                  : t("field.job.trackingOff")}
            </p>
            <p className="field-hint">{t("field.job.trackingNote")}</p>
            <p className="field-hint">{t("field.job.awake")}</p>
          </section>
        ) : null}

        {job.is_open ? (
          <div className="field-buttons field-buttons--stack">
            {/* Bill and payments live on the job sheet; only what this person may open is offered. */}
            {money.bill ? (
              <Link href={`/jobs/${job.id}#money-panel-title`} className="field-button">
                {t("field.job.payment")}
              </Link>
            ) : null}
            {money.tip ? (
              <Link href={`/jobs/${job.id}#driver-pay-title`} className="field-button">
                {t("driverPay.job.addTipField")}
              </Link>
            ) : null}
            {job.can.send_link ? (
              <button
                data-acts-at-once=""
                type="button"
                className="field-button"
                onClick={sendLink}
                disabled={busy}
              >
                {t("field.job.sendLink")}
              </button>
            ) : null}
            {link ? (
              <div className="field-note" role="status">
                <p>{t("field.job.linkReady")}</p>
                <p className="field-link">{link}</p>
                <button type="button" className="field-button" onClick={() => void copyLink()}>
                  {t("field.dispatch.copyLink")}
                </button>
              </div>
            ) : null}
            {job.can.add_proof && job.workspace.proof_of_delivery !== "none" ? (
              <>
                <button
                  type="button"
                  className="field-button"
                  onClick={() => fileInput.current?.click()}
                  disabled={busy}
                >
                  {t("field.job.addProof")}
                  {proofs.length ? ` (${proofs.length})` : ""}
                </button>
                <input
                  ref={fileInput}
                  type="file"
                  accept="image/jpeg,image/png,image/webp,image/heic"
                  capture="environment"
                  hidden
                  onChange={(e) => addProof(e.target.files?.[0])}
                />
              </>
            ) : null}
          </div>
        ) : null}

        {notes}
        {uploads}
        {checklist}

        {collect && collecting ? (
          <CollectDialog
            open
            onClose={() => setCollecting(false)}
            onDone={() => {
              try {
                sessionStorage.removeItem(noteKey);
              } catch {
                /* storage blocked */
              }
            }}
            panel={collect.panel}
            payment={collect.payment}
            currency={collect.currency}
            action={collect.action}
            withNote
          />
        ) : null}

        {job.is_open && toFill.length ? (
          <section className="field-section" aria-labelledby="fj-details">
            <h2 id="fj-details" className="field-section__title">
              {t("field.job.details")}
            </h2>
            <div className="jobs-fields">
              {toFill.map((f) => (
                <CustomField
                  key={f.id}
                  field={f}
                  stageName={
                    details!.sheet.stages.find((s) => s.id === f.required_before_stage_id)?.name ??
                    ""
                  }
                  disabled={busy || !details!.sheet.can_edit}
                  attention={needed.includes(f.id)}
                  onSave={(value, reason) =>
                    saveDetail(() =>
                      keyed(
                        details!.setValue,
                        "FieldJobView.setValue",
                      )({ jobId: job.id, fieldId: f.id, value, reason }),
                    )
                  }
                  photos={photos
                    .map((p, i) => ({ id: p.id, n: i + 1, stored: fileUrls[p.storage_path] }))
                    .filter((p) => p.stored)}
                  photosFull={photos.length >= ORDER_PHOTO_MAX}
                  onPhoto={(file) =>
                    saveDetail(() =>
                      savePhotoDetail(
                        {
                          prepareUpload: details!.prepareUpload,
                          abandonUpload: abandonProof,
                          setValue: details!.setValue,
                        },
                        job.id,
                        f.id,
                        file,
                      ),
                    )
                  }
                />
              ))}
            </div>
          </section>
        ) : null}

        {job.is_open && main === "complete" && blockers.length ? (
          <section className="field-section" aria-labelledby="fj-blockers">
            <h2 id="fj-blockers" className="field-section__title">
              {t("field.job.blockers")}
            </h2>
            <ul className="field-plain-list">
              {blockers.map((b) => (
                <li key={b}>
                  {b === "proof_needed" && isPhotoWaiting
                    ? t("field.errors.photo_waiting")
                    : b !== "fields_missing"
                      ? t(`field.errors.${b}`)
                      : missingAtEnd.length
                        ? fillFirst(missingAtEnd)
                        : t("field.job.officeDetail")}
                </li>
              ))}
            </ul>
          </section>
        ) : null}

        {job.is_open && !main ? <p className="field-hint">{t("field.job.nothingToDo")}</p> : null}

        {main ? (
          <div className="field-actionbar">
            <button
              type="button"
              className="field-main"
              disabled={busy}
              aria-busy={busy}
              onClick={main === "start" ? start : finish}
            >
              {busy
                ? t("field.job.working")
                : main === "start"
                  ? isProduct
                    ? t("field.job.deliver")
                    : t("field.job.start")
                  : moneyDue
                    ? t("money.collect.button")
                    : t("field.job.complete")}
            </button>
          </div>
        ) : null}

        <Dialog
          open={confirming}
          title={t("field.job.completeTitle")}
          description={t("field.job.completeHint")}
          onClose={() => setConfirming(false)}
          footer={
            <div className="field-dialog-actions">
              <Button variant="secondary" onClick={() => setConfirming(false)}>
                {t("field.job.cancel")}
              </Button>
              <ActionButton
                variant="primary"
                onAction={complete}
                busy={busy}
                busyLabel={t("field.job.working")}
                doneLabel={false}
              >
                {t("field.job.confirmComplete")}
              </ActionButton>
            </div>
          }
        >
          <Field
            label={t("field.job.proofNote")}
            hint={t("field.job.proofNoteHint")}
            id="fj-proof-note"
          >
            <textarea
              id="fj-proof-note"
              className="field-textarea"
              rows={3}
              maxLength={1000}
              value={note}
              onChange={(e) => keepNote(e.target.value)}
            />
          </Field>
          {error ? (
            <p className="field-note field-note--error" role="alert">
              {t(`field.errors.${error}`)}
            </p>
          ) : null}
        </Dialog>

        <Dialog
          open={clashOpen}
          title={t("field.job.clashTitle")}
          description={t("field.job.clashHint")}
          onClose={() => {
            setClashOpen(false);
            setError(null);
          }}
          footer={
            <div className="field-dialog-actions">
              <Button
                variant="secondary"
                onClick={() => {
                  setClashOpen(false);
                  setError(null);
                }}
              >
                {t("field.job.cancel")}
              </Button>
              <ActionButton
                variant="primary"
                onAction={startAnyway}
                busy={busy}
                busyLabel={t("field.job.working")}
                doneLabel={false}
                disabled={!clashReason.trim()}
              >
                {t("field.job.startAnyway")}
              </ActionButton>
            </div>
          }
        >
          <Field label={t("field.job.clashReason")} required id="fj-clash-reason">
            <textarea
              id="fj-clash-reason"
              className="field-textarea"
              rows={2}
              maxLength={300}
              value={clashReason}
              onChange={(e) => setClashReason(e.target.value)}
            />
          </Field>
          {error ? (
            <p className="field-note field-note--error" role="alert">
              {t(`field.errors.${error}`)}
            </p>
          ) : null}
        </Dialog>
      </div>
    </ServerClock>
  );
}

type Sharing = "off" | "on" | "denied";

/**
 * Shares the phone's location while the job is in progress (Phase 1 section 8.4): every 20 seconds
 * while moving, every 60 seconds when still (assumption 01-12). Stops when the server says no job
 * is recording any more (completed, cancelled, or this phone is not the tracked one).
 */
function useLocationSharing(jobId: string, active: boolean, onStopped: () => void): Sharing {
  const [state, setState] = useState<Sharing>("off");
  const last = useRef<{ latitude: number; longitude: number; at: number } | null>(null);
  const fix = useRef<{ latitude: number; longitude: number; accuracy: number } | null>(null);
  const sending = useRef(false);
  useEffect(() => {
    if (!active || typeof navigator === "undefined" || !navigator.geolocation) return;
    let stopped = false;
    let watch = 0;
    let timer = 0;
    const stop = () => {
      stopped = true;
      navigator.geolocation.clearWatch(watch);
      window.clearInterval(timer);
    };
    // Sends the latest fix when it is due: 20 seconds after moving, 60 seconds when still.
    const trySend = async () => {
      const f = fix.current;
      if (!f || stopped || sending.current) return;
      const next = { latitude: f.latitude, longitude: f.longitude, at: Date.now() };
      if (!shouldSendPoint(last.current, next)) return;
      sending.current = true;
      const r = await postField<{ stored: number }>("location", {
        latitude: next.latitude,
        longitude: next.longitude,
        accuracy_m: Math.round(f.accuracy),
        recorded_at: new Date(next.at).toISOString(),
      });
      sending.current = false;
      if (r.ok) {
        last.current = next;
        if (r.data.stored === 0 && !stopped) {
          stop();
          setState("off");
          onStopped();
        }
      }
    };
    watch = navigator.geolocation.watchPosition(
      (pos) => {
        setState("on");
        fix.current = {
          latitude: pos.coords.latitude,
          longitude: pos.coords.longitude,
          accuracy: pos.coords.accuracy,
        };
        void trySend();
      },
      (err) => setState(err.code === err.PERMISSION_DENIED ? "denied" : "off"),
      { enableHighAccuracy: true, maximumAge: 10_000, timeout: 30_000 },
    );
    // Phones often stop reporting while standing still: the last fix is sent again every minute.
    timer = window.setInterval(() => void trySend(), SEND_STILL_MS);
    return stop;
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [jobId, active]);
  return state;
}

/** Keeps the screen on while a job is in progress (Phase 1 section 8.3, Playbook 12.4 item 6). */
function useWakeLock(active: boolean) {
  useEffect(() => {
    if (!active || typeof navigator === "undefined" || !("wakeLock" in navigator)) return;
    let lock: { release: () => Promise<void> } | null = null;
    const ask = async () => {
      try {
        lock = await (
          navigator as Navigator & {
            wakeLock: { request: (t: "screen") => Promise<{ release: () => Promise<void> }> };
          }
        ).wakeLock.request("screen");
      } catch {
        lock = null;
      }
    };
    const onVisible = () => {
      if (document.visibilityState === "visible") void ask();
    };
    void ask();
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      document.removeEventListener("visibilitychange", onVisible);
      void lock?.release().catch(() => undefined);
    };
  }, [active]);
}
