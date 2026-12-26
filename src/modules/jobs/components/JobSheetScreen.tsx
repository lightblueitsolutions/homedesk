"use client";
import { sayNoConnection } from "@/core/ui/no-connection";
import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { Phone } from "lucide-react";
import { useEffect, useState, type ReactNode } from "react";
import {
  ActionButton,
  Badge,
  Button,
  Dialog,
  Icon,
  Input,
  PageHeader,
  Select,
  StageTrack,
  toast,
  useRefreshAndWait,
} from "@/core/ui";
import { t } from "@/core/i18n";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { isValidPhone } from "@/core/phone";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import {
  fieldBoxId,
  missingFields,
  stageMoves,
  telHref,
  type CancelCategory,
  type JobsErrorKey,
  type JobsResult,
  type Sheet,
  type SheetField,
  type SheetStage,
} from "../model";
import { CustomField, fillFirst, openFieldBox, useNeededFields } from "./CustomField";
import { FlagChips } from "@/modules/customers/components/FlagChips";
import { jobMapsUrl } from "@/modules/field/model";
import { showExtraCharge, type JobExtras } from "../extras";
import { JobHistory } from "./JobHistory";
import { JobNotesPanel, type JobNoteActions } from "./JobNotesPanel";
import { RemoveDialog } from "./RemoveDialog";
import { OrderTimers, ServerClock } from "./LiveTimer";
import { ErrorList } from "./ErrorList";
import type { MissedKind } from "../entry-extras";
import {
  EditRequestDialog,
  type RequestParts,
  type RequestPatch,
  type SavedAddress,
} from "./EditRequest";
import {
  ORDER_PHOTO_MAX,
  savePhotoDetail,
  uploadForm,
  type FileMeta,
  type UploadTicket,
} from "../direct-upload";
import { CancelDialog as CategoryCancelDialog } from "./PendingLeadCard";
import {
  CodeCancelDialog,
  type CodeCancelActions,
} from "@/modules/sms-options/ui/CodeCancelDialog";
import { CollectDialog, type CompleteAndCollect } from "@/modules/money/components/CollectDialog";
import type { JobPanel, JobPayment } from "@/modules/money/model";
import { displayPhone } from "@/core/phone";

type Done = JobsResult<unknown>;

export interface JobSheetActions {
  confirm: WithKey<(jobId: string) => Promise<Done>>;
  move: WithKey<
    (input: { jobId: string; stageId: string; reason: string | null }) => Promise<Done>
  >;
  /** Cancel with one of the company's reasons and an explanation (DL-322). */
  cancel: WithKey<
    (input: { jobId: string; categoryId: string; text: string | null }) => Promise<Done>
  >;
  decideCancel: WithKey<
    (input: { jobId: string; approve: boolean; note: string | null }) => Promise<Done>
  >;
  decideVerification: WithKey<
    (input: {
      jobId: string;
      approve: boolean;
      note: string | null;
      outcome: "cancel" | "back_to_new" | null;
    }) => Promise<Done>
  >;
  setMobile: WithKey<(input: { jobId: string; mobile: string }) => Promise<Done>>;
  setValue: WithKey<
    (input: {
      jobId: string;
      fieldId: string;
      value: string | number | boolean | null;
      reason: string | null;
    }) => Promise<Done>
  >;
  /** Records a job file and returns a one-time upload ticket (the browser then sends the file). */
  prepareUpload: WithKey<(meta: FileMeta) => Promise<JobsResult<UploadTicket>>>;
  abandonUpload: WithKey<(attachmentId: string) => Promise<Done>>;
  fileLink: (path: string) => Promise<string | null>;
  /** Takes a wrong photo off the order (DL-5905). */
  removeFile?: WithKey<(input: { attachmentId: string; reason: string }) => Promise<Done>>;
  notes?: JobNoteActions;
}

/**
 * The last step with money (DL-854): when given, "Move to Completed" opens the money module's
 * "Collect payment and complete" window instead of moving straight away.
 */
export interface SheetCollect {
  panel: JobPanel;
  payment: JobPayment;
  currency: string;
  action: CompleteAndCollect;
}

/** Money reasons a job cannot be completed: the collect window asks for them instead. */
const MONEY_BLOCKERS = new Set(["invoice_missing", "balance_due"]);

export interface SheetPermissions {
  move: boolean;
  cancel: boolean;
  approveCancel: boolean;
  verify: boolean;
  /** "Dispatch" in this branch: shows the link to the field module's dispatch panel. */
  dispatch?: boolean;
}

/** One job, everything about it, and what can be done next (Phase 1 sections 7.3 to 7.9). */
export function JobSheetScreen({
  sheet,
  serverTime,
  created,
  missed = [],
  unlinked = null,
  can,
  actions,
  money,
  uploads,
  checklist,
  categories = [],
  collect,
  codeCancel,
  countryCode = "",
  request,
  extras = null,
  currency = "",
}: {
  sheet: Sheet;
  /** Flags, staff notes and the whole history (DL-5901..5907). */
  extras?: JobExtras | null;
  currency?: string;
  serverTime: string;
  /** The company's phone country code, for the number box (standard 12.4). */
  countryCode?: string;
  created: number;
  /** What of a new entry could not be saved with it (DL-5918). */
  missed?: MissedKind[];
  /** The page of the lead this order was made from and could not be linked to (DL-603). */
  unlinked?: string | null;
  can: SheetPermissions;
  actions: JobSheetActions;
  /** The money module's payment panel (Phase 1 section 9.1), when the person may see it. */
  money?: ReactNode;
  /** The order photo or file the workspace asks for (P1-M8, DL-400). */
  uploads?: ReactNode;
  checklist?: ReactNode;
  /** The company's cancel reasons. */
  categories?: CancelCategory[];
  /** The last step with money (DL-854); without it, Completed is a plain move. */
  collect?: SheetCollect | null;
  /**
   * Cancel with the customer's code (Phase 3 section 14): given when the company asks for it and a
   * code can be sent now. A manager who approves cancellations keeps the plain cancel.
   */
  codeCancel?: WithKey<CodeCancelActions | null>;
  /** "Edit request" (DL-5419): the company's day and the customer's saved addresses. */
  request?: {
    today: string;
    hasSlot?: boolean;
    addresses: SavedAddress[];
    save: WithKey<(input: { jobId: string; seen: RequestParts } & RequestPatch) => Promise<Done>>;
  };
}) {
  const formats = useFormats();
  const { job } = sheet;
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const [dialog, setDialog] = useState<
    null | "cancel" | "hold" | "reject" | "decideCancel" | "request" | "removeFile"
  >(null);
  const [fileToRemove, setFileToRemove] = useState<string | null>(null);
  const [collecting, setCollecting] = useState(false);
  const [heldUp, setHeldUp] = useState<{ id: string; number: string; why: string } | null>(null);
  // The empty details that stopped the last step: named in the message and marked on their boxes.
  const { needed, need } = useNeededFields();
  const askFor = (missing: SheetField[]) => {
    toast.error(fillFirst(missing));
    need(missing);
  };
  // Sent here from the dispatch panel or the phone with a detail to fill (#job-field-…).
  useEffect(() => {
    const field = sheet.fields.find((f) => `#${fieldBoxId(f.id)}` === window.location.hash);
    if (field) openFieldBox(field.id);
    // Once, when the page opens.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const current = sheet.stages.find((s) => s.id === job.stage_id) ?? null;
  const ended = Boolean(job.completed_at || job.cancelled_at);
  const open = !ended && !job.cancel_requested_at;
  const moves = stageMoves(sheet.stages, job.stage_id);
  // Something to collect or an invoice to enter: Completed opens the collect window (DL-854).
  const moneyDue = Boolean(
    collect && (Number(collect.payment.balance_due) > 0 || collect.payment.needs_invoice),
  );
  // With the collect window, money is asked at the last step, not listed as a blocker earlier.
  const blockers = collect
    ? sheet.completion_blockers.filter((b) => !MONEY_BLOCKERS.has(b))
    : sheet.completion_blockers;
  const stageName = (id: string | null) => sheet.stages.find((s) => s.id === id)?.name ?? "";

  // A save keeps its button busy until the page shows the result (standard 8.1 section 25.4);
  // the other buttons wait with it, so nothing is sent twice.
  const [, refreshAndWait] = useRefreshAndWait();
  const run = async (fn: () => Promise<Done>, missing: SheetField[] = []) => {
    setBusy(true);
    setErrors([]);
    setHeldUp(null);
    const r = await answered(fn);
    if (!r.ok) {
      setBusy(false);
      // In a dialog the refusal stays beside its button; on the page it floats over it, so the
      // stages never jump down (section 25.2).
      if (dialog) setErrors(r.errors);
      // Somebody else was first: the page, also behind a window, shows what they changed.
      if (r.errors.some((e) => MOVED_ON.has(e))) void refreshAndWait();
      if (r.errors.includes("request_changed")) return false;
      if (missing.length && !r.heldUpBy && r.errors.includes("fields_missing")) askFor(missing);
      else {
        const why = r.errors.map((e) => t(`jobs.errors.${e}`)).join(" ");
        // Another order of the trip stays on the page with a button to open it (DL-5910).
        if (r.heldUpBy) setHeldUp({ ...r.heldUpBy, why });
        else toast.error(why);
      }
      return false;
    }
    setDialog(null);
    await refreshAndWait();
    setBusy(false);
    return true;
  };

  const openFile = (path: string) =>
    void actions.fileLink(path).then((url) => {
      if (url) window.open(url, "_blank", "noopener,noreferrer");
    }, sayNoConnection);
  // A photo whose sending broke off keeps no place among the order's five (DL-6216).
  const isBroken = (file: { id: string }) => extras?.broken_files?.includes(file.id) ?? false;
  const isArriving = (file: { id: string }) => extras?.arriving_files?.includes(file.id) ?? false;
  const orderPhotos = sheet.files
    .filter((file) => file.purpose === "job_photo" && !isBroken(file))
    .map((file, i) => ({ id: file.id, n: i + 1, name: file.file_name }));
  const photoOf = (f: SheetField) =>
    f.type === "photo" ? sheet.files.find((file) => file.id === f.value) : undefined;

  // Dispatch needs a person and a transport. Until both are chosen the step opens the dispatch
  // panel, never a move that is always refused; once they are chosen (a saved crew, the other
  // orders of a trip) it is one tap, and "Change staff" opens the panel.
  const crewReady =
    Boolean(job.transport_option_id) &&
    (Boolean(job.external_driver_id) || sheet.team.some((m) => m.role === "assigned"));
  const isOut = sheet.stages.some(
    (s) => s.tag === "dispatched" && current && s.sort_order <= current.sort_order,
  );
  // A company may have several stages of this kind: the first sends the order out, the later ones
  // are plain moves, open once there is a crew.
  const sendOut = isOut ? undefined : moves.forward.find((s) => s.tag === "dispatched");
  const forward = moves.forward.filter(
    (s) => s.tag !== "dispatched" || (can.dispatch && (s === sendOut || crewReady)),
  );
  const panelLinkAbove = !sendOut || crewReady;
  const moveTo = (s: SheetStage) => {
    const missing = missingFields(sheet, s.id);
    // Money is not asked for before an order that cannot be completed yet.
    if (s.tag === "completed" && moneyDue) {
      if (!missing.length) return setCollecting(true);
      askFor(missing);
      // Someone else may have filled it since this page opened: the next tap then goes through.
      return void refreshAndWait();
    }
    return run(
      () =>
        keyedAnswer(
          actions.move,
          "JobSheetScreen.move",
        )({ jobId: job.id, stageId: s.id, reason: null }),
      missing,
    );
  };
  // One "Open map": the link given at first entry has its own place below (DL-321). Else the address
  // opens by its exact place, its link or its words; the middle of a PIN code area is no place (DL-5938).
  const isArea = sheet.address?.location_source === "pincode_centre";
  const mapHref =
    sheet.address && !job.location_link
      ? jobMapsUrl(
          isArea ? { ...sheet.address, latitude: null, longitude: null } : sheet.address,
          sheet.address.map_link,
        )
      : null;
  const completedStage = sheet.stages.find((s) => s.tag === "completed");
  const missingAtEnd = completedStage ? missingFields(sheet, completedStage.id) : [];

  const status = job.cancelled_at
    ? { tone: "danger" as const, text: t("jobs.sheet.cancelled") }
    : job.completed_at
      ? { tone: "brand" as const, text: t("jobs.sheet.completed") }
      : job.is_pending_lead
        ? { tone: "warn" as const, text: t("jobs.sheet.pendingLead") }
        : { tone: "info" as const, text: current?.name ?? "" };

  return (
    <ServerClock serverTime={serverTime}>
      <div className="app-stack jobs-sheet">
        <PageHeader
          title={job.job_number}
          breadcrumbs={[t("jobs.nav.group"), sheet.workspace.name]}
          meta={
            <span className="jobs-sheet__meta">
              <Badge tone={status.tone} glyph={<Icon name="orders" size={12} />}>
                {status.text}
              </Badge>
              <span className="jobs-muted">{sheet.branch_name}</span>
            </span>
          }
          actions={
            <div className="jobs-actions">
              {sheet.workspace.type === "product_delivery" && !job.cancelled_at ? (
                <Link className="jobs-link-button" href={`/jobs/${job.id}/slip`}>
                  <Icon name="receipt" size={16} />
                  <span>{t("jobs.slip.print")}</span>
                </Link>
              ) : null}
              <Link
                className="jobs-link-button jobs-link-button--quiet"
                href={`/jobs?w=${job.workspace_id}`}
              >
                {t("jobs.sheet.backToBoard")}
              </Link>
            </div>
          }
        />

        {extras?.flags.length ? <FlagChips flags={extras.flags} /> : null}
        {open && showExtraCharge(Boolean(job.external_driver_id), extras) ? (
          <p className="jobs-notice">{t("jobs.sheet.extraCharge")}</p>
        ) : null}

        {created > 1 ? (
          <p className="jobs-notice" role="status">
            {t("jobs.sheet.createdTrip", { count: created })}
          </p>
        ) : created === 1 ? (
          <p className="jobs-notice" role="status">
            {t("jobs.sheet.created")}
          </p>
        ) : null}
        {missed.length ? (
          <p className="jobs-notice jobs-notice--warn" role="alert">
            {t("jobs.sheet.missed", {
              what: new Intl.ListFormat("en-GB", { type: "conjunction" }).format(
                missed.map((k) => t(`jobs.sheet.missedKind.${k}`)),
              ),
            })}{" "}
            {created > 1 ? t("jobs.sheet.missedTrip") : ""}
          </p>
        ) : null}
        {unlinked ? (
          <div className="jobs-notice jobs-notice--warn" role="alert">
            {t("jobs.sheet.unlinked")}{" "}
            <Link className="jobs-link-button jobs-link-button--quiet" href={unlinked}>
              {t("jobs.sheet.openUnlinked")}
            </Link>
          </div>
        ) : null}
        {heldUp ? (
          <div className="jobs-notice jobs-notice--warn" role="alert">
            {t("jobs.trip.heldUp", { number: heldUp.number, reason: heldUp.why })}{" "}
            <Link className="jobs-link-button jobs-link-button--quiet" href={`/jobs/${heldUp.id}`}>
              {t("jobs.trip.openOrder", { number: heldUp.number })}
            </Link>
          </div>
        ) : null}

        <div className="jobs-timers-row">
          <OrderTimers
            enteredAt={job.created_at}
            stageChangedAt={job.stage_changed_at}
            endedAt={job.completed_at ?? job.cancelled_at}
            stageLabel={job.is_pending_lead ? t("jobs.card.waiting") : undefined}
            className="jobs-timer jobs-timer--big"
          />
        </div>

        {can.dispatch && open && !job.is_pending_lead && panelLinkAbove ? (
          <div className="jobs-actions">
            <Link className="jobs-link-button" href={`/jobs/${job.id}/dispatch`}>
              {crewReady ? t("jobs.sheet.changeStaff") : t("field.dispatch.open")}
            </Link>
          </div>
        ) : null}

        {job.cancel_requested_at && !job.cancelled_at ? (
          <div className="jobs-alert" role="status">
            <Icon name="alert" size={20} />
            <span>
              {t("jobs.sheet.cancelWaiting", {
                reason:
                  job.cancel_reason === "category"
                    ? (sheet.cancel_category ?? "")
                    : t(`jobs.cancelReason.${job.cancel_reason}`),
              })}
            </span>
            {(extras ? extras.may_decide_cancellation : can.approveCancel) ? (
              <Button size="sm" variant="secondary" onClick={() => setDialog("decideCancel")}>
                {t("jobs.sheet.decide")}
              </Button>
            ) : null}
          </div>
        ) : null}

        {open && job.is_pending_lead ? (
          <Panel title={t("jobs.sheet.nextTitle")}>
            <p>{t("jobs.sheet.pendingHelp")}</p>
            <div className="jobs-actions">
              {can.move ? (
                <ActionButton
                  variant="primary"
                  disabled={busy}
                  icon={<Icon name="check" size={16} />}
                  onAction={() =>
                    run(() => keyedAnswer(actions.confirm, "JobSheetScreen.confirm")(job.id))
                  }
                  doneLabel={false}
                >
                  {t("jobs.home.confirm")}
                </ActionButton>
              ) : null}
              {can.cancel ? (
                <Button variant="danger" disabled={busy} onClick={() => setDialog("cancel")}>
                  {t("jobs.sheet.cancel")}
                </Button>
              ) : null}
            </div>
          </Panel>
        ) : null}

        {!job.is_pending_lead ? (
          <Panel title={t("jobs.sheet.stagesTitle")}>
            {/* Vertical: a company may have any number of stages, and a row of them would
                scroll sideways on a phone (requirement 1). */}
            <StageTrack
              orientation="vertical"
              stages={sheet.stages
                .filter((s) => !s.is_hidden && s.tag !== "cancelled")
                .map((s) => ({
                  id: s.id,
                  label: s.name,
                  state: stageState(s, current, job.completed_at !== null),
                }))}
            />
            {open && current?.tag === "verification" && can.verify ? (
              <VerificationBox
                sheet={sheet}
                photo={photoState(
                  sheet.files.filter((f) => f.purpose === "verification_photo" && !isBroken(f)),
                  isArriving,
                )}
                busy={busy}
                onApprove={(note) =>
                  run(() =>
                    keyedAnswer(
                      actions.decideVerification,
                      "JobSheetScreen.decideVerification",
                    )({
                      jobId: job.id,
                      approve: true,
                      note,
                      outcome: null,
                    }),
                  )
                }
                onReject={() => setDialog("reject")}
              />
            ) : null}
            {open ? (
              <div className="jobs-actions">
                {forward.map((s) =>
                  s === sendOut && !crewReady ? (
                    <Link
                      key={s.id}
                      className={
                        s === moves.forward[0]
                          ? "jobs-link-button"
                          : "jobs-link-button jobs-link-button--quiet"
                      }
                      href={`/jobs/${job.id}/dispatch`}
                    >
                      {t("field.dispatch.open")}
                    </Link>
                  ) : (
                    <ActionButton
                      key={s.id}
                      variant={s === moves.forward[0] ? "primary" : "secondary"}
                      disabled={busy}
                      onAction={() => moveTo(s)}
                      doneLabel={false}
                    >
                      {s.tag === "completed" && moneyDue
                        ? t("money.collect.button")
                        : s === sendOut
                          ? t("field.dispatch.open")
                          : t("jobs.sheet.moveTo", { stage: s.name })}
                    </ActionButton>
                  ),
                )}
                {moves.onHold && can.move ? (
                  <Button variant="secondary" disabled={busy} onClick={() => setDialog("hold")}>
                    {t("jobs.sheet.putOnHold")}
                  </Button>
                ) : null}
                {moves.back && can.move ? (
                  <ActionButton
                    variant="ghost"
                    disabled={busy}
                    onAction={() =>
                      run(() =>
                        keyedAnswer(
                          actions.move,
                          "JobSheetScreen.move",
                        )({
                          jobId: job.id,
                          stageId: moves.back!.id,
                          reason: null,
                        }),
                      )
                    }
                    doneLabel={false}
                  >
                    {t("jobs.sheet.moveBack", { stage: moves.back.name })}
                  </ActionButton>
                ) : null}
                {can.cancel ? (
                  <Button variant="danger" disabled={busy} onClick={() => setDialog("cancel")}>
                    {t("jobs.sheet.cancel")}
                  </Button>
                ) : null}
              </div>
            ) : null}
            {open && blockers.length ? (
              <div className="jobs-blockers">
                <p className="jobs-muted">{t("jobs.sheet.blockersTitle")}</p>
                <ul>
                  {blockers.map((b) => (
                    <li key={b}>
                      {b === "fields_missing" && missingAtEnd.length
                        ? fillFirst(missingAtEnd)
                        : t(`jobs.errors.${b}`)}
                    </li>
                  ))}
                </ul>
              </div>
            ) : null}
          </Panel>
        ) : null}

        {money}

        {collect && collecting ? (
          <CollectDialog
            open
            onClose={() => setCollecting(false)}
            panel={collect.panel}
            payment={collect.payment}
            currency={collect.currency}
            action={collect.action}
            withNote={collect.panel.me.on_job}
          />
        ) : null}

        <div className="jobs-sheet__grid">
          <Panel title={t("jobs.sheet.customerTitle")}>
            {sheet.customer ? (
              <>
                <Link href={`/customers/${sheet.customer.id}`} className="jobs-strong-link">
                  {sheet.person?.name ?? sheet.customer.name}
                </Link>
                {sheet.person ? (
                  <p className="jobs-muted">
                    {t("jobs.card.forPerson", { name: sheet.customer.name })}
                  </p>
                ) : null}
                {job.is_number_pending ? (
                  <AddMobile
                    busy={busy}
                    countryCode={countryCode}
                    onSave={(mobile) =>
                      run(() =>
                        keyedAnswer(
                          actions.setMobile,
                          "JobSheetScreen.setMobile",
                        )({ jobId: job.id, mobile }),
                      )
                    }
                  />
                ) : (
                  <CallNumber
                    name={sheet.person?.name ?? sheet.customer.name}
                    mobile={sheet.customer.mobile}
                    countryCode={countryCode}
                  />
                )}
              </>
            ) : null}
            {sheet.address ? (
              <div className="jobs-address">
                <p>{sheet.address.address_text}</p>
                <p className="jobs-muted">
                  {[sheet.address.landmark, sheet.address.pin_code].filter(Boolean).join(" · ")}
                </p>
                {mapHref ? (
                  <p>
                    <a href={mapHref} target="_blank" rel="noreferrer noopener">
                      {t("jobs.sheet.openMap")}
                    </a>
                  </p>
                ) : null}
              </div>
            ) : (
              <p className="jobs-muted">{t("jobs.sheet.noAddress")}</p>
            )}
            {/* The location as given at first entry (DL-321): fixed, whatever the address says later. */}
            {job.location_kind !== "none" ? (
              <p>
                <Badge tone={job.location_kind === "map_link" ? "brand" : "neutral"} dot={false}>
                  {t(`jobs.locationKind.${job.location_kind}`)}
                </Badge>{" "}
                {job.location_link ? (
                  <a href={job.location_link} target="_blank" rel="noreferrer noopener">
                    {t("jobs.sheet.openMap")}
                  </a>
                ) : null}
              </p>
            ) : null}
          </Panel>

          <Panel title={t("jobs.sheet.requestTitle")}>
            <p className="jobs-needs">{job.needs_text}</p>
            <dl className="jobs-dl">
              <dt>{t("jobs.entry.requestedOn")}</dt>
              <dd>
                {formats.day(job.requested_on)}
                {job.requested_window ? ` · ${job.requested_window}` : ""}
              </dd>
              <dt>{t("jobs.entry.source")}</dt>
              <dd>{t(`jobs.source.${job.order_source}`)}</dd>
              {job.is_deferred ? (
                <>
                  <dt>{t("jobs.entry.callBackOn")}</dt>
                  <dd>{formats.day(job.call_back_on)}</dd>
                  <dt>{t("jobs.sheet.deferWhy")}</dt>
                  <dd>
                    {[
                      job.defer_reason ? t(`jobs.defer.${job.defer_reason}`) : "",
                      job.defer_reason_text ?? "",
                    ]
                      .filter(Boolean)
                      .join(" · ")}
                  </dd>
                  {job.defer_offer ? (
                    <>
                      <dt>{t("jobs.sheet.deferOffer")}</dt>
                      <dd>{job.defer_offer}</dd>
                    </>
                  ) : null}
                </>
              ) : null}
              <dt>{t("jobs.sheet.team")}</dt>
              <dd>
                {sheet.team.length
                  ? sheet.team.map((m) => m.name).join(", ")
                  : t("jobs.sheet.noTeam")}
              </dd>
            </dl>
            {sheet.can_edit && request ? (
              <div className="jobs-actions">
                <Button
                  size="sm"
                  variant="secondary"
                  disabled={busy}
                  onClick={() => {
                    setErrors([]);
                    setDialog("request");
                  }}
                >
                  {t("jobs.sheet.editRequest")}
                </Button>
              </div>
            ) : null}
            {sheet.trip_jobs.length ? (
              <p>
                {t("jobs.sheet.sameTrip")}{" "}
                {sheet.trip_jobs.map((tj, i) => (
                  <span key={tj.id}>
                    {i ? ", " : ""}
                    <Link href={`/jobs/${tj.id}`} className="jobs-number">
                      {tj.job_number}
                    </Link>
                  </span>
                ))}
              </p>
            ) : null}
            {job.trip_id ? (
              <div className="jobs-actions">
                <Link
                  className="jobs-link-button jobs-link-button--quiet"
                  href={`/jobs/trip/${job.trip_id}`}
                >
                  {t("jobs.trip.open")}
                </Link>
              </div>
            ) : null}
          </Panel>
        </div>

        {sheet.fields.length ? (
          <Panel title={t("jobs.sheet.fieldsTitle")}>
            <div className="jobs-fields">
              {sheet.fields.map((f) => (
                <CustomField
                  key={f.id}
                  field={f}
                  stageName={stageName(f.required_before_stage_id)}
                  disabled={!sheet.can_edit || busy}
                  attention={needed.includes(f.id)}
                  onSave={(value, reason) =>
                    run(async () => {
                      // A photo whose sending broke off is on the list without its picture.
                      const photo =
                        f.type === "photo" && sheet.files.find((file) => file.id === value);
                      if (photo && !(await actions.fileLink(photo.storage_path)))
                        return { ok: false, errors: ["photo_not_stored"] };
                      return keyedAnswer(
                        actions.setValue,
                        "JobSheetScreen.setValue",
                      )({
                        jobId: job.id,
                        fieldId: f.id,
                        value,
                        reason,
                      });
                    })
                  }
                  onPhoto={(file) => run(() => savePhotoDetail(actions, job.id, f.id, file))}
                  photos={orderPhotos}
                  photosFull={orderPhotos.length >= ORDER_PHOTO_MAX}
                  onView={photoOf(f) ? () => openFile(photoOf(f)!.storage_path) : undefined}
                />
              ))}
            </div>
          </Panel>
        ) : null}

        {extras && actions.notes ? (
          <JobNotesPanel jobId={job.id} notes={extras.notes} actions={actions.notes} />
        ) : null}

        {uploads}
        {checklist}

        <Panel title={t("jobs.sheet.filesTitle")}>
          {sheet.files.length ? (
            <ul className="jobs-files">
              {sheet.files.map((f) => (
                <li key={f.id}>
                  <span>{t(`jobs.purpose.${f.purpose}`)}</span>
                  <span className="jobs-muted">
                    {f.file_name ?? ""}
                    {isBroken(f) ? ` · ${t("jobs.uploads.notFinished")}` : null}
                    {isArriving(f) ? ` · ${t("jobs.uploads.arriving")}` : null}
                  </span>
                  <span className="order-uploads__buttons">
                    {isBroken(f) || isArriving(f) ? null : (
                      <Button size="sm" variant="ghost" onClick={() => openFile(f.storage_path)}>
                        {t("jobs.sheet.view")}
                      </Button>
                    )}
                    {actions.removeFile && extras?.removable_files.includes(f.id) ? (
                      <Button
                        size="sm"
                        variant="ghost"
                        disabled={busy}
                        onClick={() => {
                          setErrors([]);
                          setFileToRemove(f.id);
                          setDialog("removeFile");
                        }}
                      >
                        {t("jobs.sheet.removeFile")}
                      </Button>
                    ) : null}
                  </span>
                </li>
              ))}
            </ul>
          ) : (
            <p className="jobs-muted">{t("jobs.sheet.noFiles")}</p>
          )}
          {!job.cancelled_at ? (
            <UploadForm
              jobId={job.id}
              busy={busy}
              onUpload={(fd) =>
                run(() => uploadForm(actions.prepareUpload, actions.abandonUpload, fd))
              }
            />
          ) : null}
        </Panel>

        <Panel title={t("jobs.sheet.historyTitle")}>
          <JobHistory
            // Without the whole history (Support looking in), the stage moves are still told.
            entries={
              extras?.history ??
              sheet.history.map((h) => ({ kind: "stage" as const, is_system: !h.by, ...h }))
            }
            stageName={stageName}
            currency={currency}
          />
        </Panel>

        {dialog === "cancel" && codeCancel && !can.approveCancel && !job.is_pending_lead ? (
          <CodeCancelDialog
            jobId={job.id}
            jobNumber={job.job_number}
            categories={categories}
            actions={codeCancel}
            onClose={() => setDialog(null)}
            onDone={() => {
              setDialog(null);
              void refreshAndWait();
            }}
          />
        ) : dialog === "cancel" ? (
          <CategoryCancelDialog
            jobId={job.id}
            jobNumber={job.job_number}
            categories={categories}
            onClose={() => setDialog(null)}
            onDone={() => {
              setDialog(null);
              void refreshAndWait();
            }}
            cancel={async (input) => {
              const r = await keyedAnswer(actions.cancel, "JobSheetScreen.cancel")(input);
              return r.ok ? { ok: true as const, data: "cancelled" as const } : r;
            }}
          />
        ) : null}
        {dialog === "removeFile" && fileToRemove && actions.removeFile ? (
          <RemoveDialog
            title={t("jobs.sheet.removeFileTitle")}
            label={t("jobs.sheet.removeFileReason")}
            hint={t("jobs.sheet.removeFileHint")}
            busy={busy}
            errors={errors}
            onClose={() => setDialog(null)}
            onRemove={(reason) =>
              run(() =>
                keyedAnswer(
                  actions.removeFile!,
                  "JobSheetScreen.removeFile",
                )({ attachmentId: fileToRemove, reason }),
              )
            }
          />
        ) : null}
        {dialog === "hold" && moves.onHold ? (
          <ReasonDialog
            title={t("jobs.sheet.putOnHold")}
            busy={busy}
            errors={errors}
            onClose={() => setDialog(null)}
            onSave={(reason) =>
              run(() =>
                keyedAnswer(
                  actions.move,
                  "JobSheetScreen.move",
                )({ jobId: job.id, stageId: moves.onHold!.id, reason }),
              )
            }
          />
        ) : null}
        {dialog === "reject" ? (
          <RejectDialog
            busy={busy}
            errors={errors}
            onClose={() => setDialog(null)}
            onSave={(note, outcome) =>
              run(() =>
                keyedAnswer(
                  actions.decideVerification,
                  "JobSheetScreen.decideVerification",
                )({
                  jobId: job.id,
                  approve: false,
                  note,
                  outcome,
                }),
              )
            }
          />
        ) : null}
        {dialog === "request" && request ? (
          <EditRequestDialog
            request={{
              needs: job.needs_text,
              on: job.requested_on,
              window: job.requested_window,
              addressId: sheet.address?.id ?? null,
              landmark: sheet.address?.landmark ?? null,
            }}
            isAddressHidden={Boolean(job.address_id) && !sheet.address}
            addresses={request.addresses}
            today={request.today}
            isDone={Boolean(job.completed_at)}
            hasSlot={request.hasSlot}
            errors={errors}
            onClose={() => setDialog(null)}
            onSave={(patch, seen) =>
              run(() =>
                keyedAnswer(
                  request.save,
                  "JobSheetScreen.request.save",
                )({ jobId: job.id, seen, ...patch }),
              )
            }
          />
        ) : null}
        {dialog === "decideCancel" ? (
          <DecideCancelDialog
            isOwn={Boolean(extras?.is_own_cancel_request)}
            busy={busy}
            errors={errors}
            onClose={() => setDialog(null)}
            onDecide={(approve, note) =>
              run(() =>
                keyedAnswer(
                  actions.decideCancel,
                  "JobSheetScreen.decideCancel",
                )({ jobId: job.id, approve, note }),
              )
            }
          />
        ) : null}
      </div>
    </ServerClock>
  );
}

/** Refusals that mean the order is no longer what this page shows. */
const MOVED_ON = new Set(["request_changed", "stage_invalid", "job_ended", "cancel_pending"]);

function stageState(
  s: SheetStage,
  current: SheetStage | null,
  completed: boolean,
): "done" | "current" | "todo" {
  if (!current) return "todo";
  if (s.id === current.id) return completed ? "done" : "current";
  return s.sort_order < current.sort_order ? "done" : "todo";
}

function Panel({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="jobs-panel">
      <h2 className="jobs-panel__title">{title}</h2>
      {children}
    </section>
  );
}

/** A picture that is there counts; one on its way is waited for; else one has to be added (DL-6217). */
const photoState = <F,>(files: F[], isArriving: (file: F) => boolean) =>
  files.some((f) => !isArriving(f)) ? "there" : files.length ? "arriving" : "missing";

function VerificationBox({
  sheet,
  photo,
  busy,
  onApprove,
  onReject,
}: {
  sheet: Sheet;
  photo: "there" | "arriving" | "missing";
  busy: boolean;
  onApprove: (note: string | null) => Promise<unknown> | void;
  onReject: () => void;
}) {
  const [note, setNote] = useState("");
  if (sheet.job.verification_decision === "approved") {
    return <p className="jobs-notice">{t("jobs.sheet.verificationApproved")}</p>;
  }
  return (
    <div className="jobs-verify">
      <p>
        {photo === "there"
          ? t("jobs.sheet.verifyHelp")
          : photo === "arriving"
            ? t("jobs.sheet.verifyArriving")
            : t("jobs.errors.photo_required")}
      </p>
      <Field label={t("jobs.sheet.note")}>
        <Input value={note} maxLength={500} onChange={(e) => setNote(e.target.value)} />
      </Field>
      <div className="jobs-actions">
        <ActionButton
          variant="primary"
          disabled={busy || photo !== "there"}
          onAction={() => onApprove(note.trim() || null)}
          doneLabel={false}
        >
          {t("jobs.sheet.approve")}
        </ActionButton>
        <Button variant="danger" disabled={busy} onClick={onReject}>
          {t("jobs.sheet.reject")}
        </Button>
      </div>
    </div>
  );
}

/**
 * The customer's number, and one press to call it. With numbers hidden on screen this link is how
 * the desk reaches the customer from the order (DL-5248).
 */
function CallNumber({
  name,
  mobile,
  countryCode,
}: {
  name: string;
  mobile: string | null;
  countryCode: string;
}) {
  if (!mobile) return null;
  const number = displayPhone(mobile);
  return (
    <a
      className="jobs-dial hd-focusable"
      href={telHref(mobile, countryCode)}
      aria-label={t("jobs.home.dial", { name, number })}
    >
      <Phone size={16} aria-hidden="true" />
      <span className="jobs-mono">{number}</span>
    </a>
  );
}

function AddMobile({
  busy,
  onSave,
  countryCode,
}: {
  busy: boolean;
  onSave: (mobile: string) => Promise<unknown> | void;
  countryCode: string;
}) {
  const [mobile, setMobile] = useState("");
  return (
    <div className="jobs-inline">
      <p className="jobs-muted">{t("jobs.card.numberPending")}</p>
      <Field label={t("jobs.entry.mobile")}>
        <PhoneInput value={mobile} defaultCode={countryCode} onChange={setMobile} />
      </Field>
      <ActionButton
        variant="secondary"
        disabled={busy || !isValidPhone(mobile)}
        onAction={() => onSave(mobile)}
      >
        {t("jobs.sheet.addMobile")}
      </ActionButton>
    </div>
  );
}

function UploadForm({
  jobId,
  busy,
  onUpload,
}: {
  jobId: string;
  busy: boolean;
  onUpload: (fd: FormData) => Promise<unknown> | void;
}) {
  const [purpose, setPurpose] = useState("job_photo");
  const [file, setFile] = useState<File | null>(null);
  return (
    <div className="jobs-upload">
      <Field label={t("jobs.sheet.filePurpose")}>
        <Select
          value={purpose}
          onChange={(e) => setPurpose(e.target.value)}
          options={["job_photo", "verification_photo", "proof_of_delivery"].map((p) => ({
            value: p,
            label: t(`jobs.purpose.${p}`),
          }))}
        />
      </Field>
      <Field label={t("jobs.sheet.file")} hint={t("jobs.sheet.fileHint")}>
        <input
          type="file"
          accept="image/jpeg,image/png,image/webp,image/heic,image/heif"
          className="cust-file"
          onChange={(e) => setFile(e.target.files?.[0] ?? null)}
        />
      </Field>
      <ActionButton
        variant="secondary"
        disabled={busy || !file}
        busyLabel={t("core.feel.sending")}
        onAction={() => {
          if (!file) return;
          const fd = new FormData();
          fd.set("jobId", jobId);
          fd.set("purpose", purpose);
          fd.set("file", file);
          return onUpload(fd);
        }}
      >
        {t("jobs.sheet.upload")}
      </ActionButton>
    </div>
  );
}

function ReasonDialog({
  title,
  busy,
  errors,
  onClose,
  onSave,
}: {
  title: string;
  busy: boolean;
  errors: JobsErrorKey[];
  onClose: () => void;
  onSave: (reason: string) => Promise<unknown> | void;
}) {
  const [text, setText] = useState("");
  return (
    <Dialog
      open
      title={title}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("jobs.common.close")}
          </Button>
          <ActionButton
            variant="primary"
            disabled={busy || !text.trim()}
            onAction={() => onSave(text.trim())}
          >
            {t("jobs.common.save")}
          </ActionButton>
        </div>
      }
    >
      <div className="app-stack">
        <Field label={t("jobs.sheet.reason")} required>
          <Input value={text} maxLength={300} onChange={(e) => setText(e.target.value)} />
        </Field>
        <ErrorList errors={errors} />
      </div>
    </Dialog>
  );
}

function RejectDialog({
  busy,
  errors,
  onClose,
  onSave,
}: {
  busy: boolean;
  errors: JobsErrorKey[];
  onClose: () => void;
  onSave: (note: string | null, outcome: "cancel" | "back_to_new") => Promise<unknown> | void;
}) {
  const [note, setNote] = useState("");
  const [outcome, setOutcome] = useState<"cancel" | "back_to_new">("back_to_new");
  return (
    <Dialog
      open
      title={t("jobs.sheet.rejectTitle")}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("jobs.common.close")}
          </Button>
          <ActionButton
            variant="danger"
            disabled={busy}
            onAction={() => onSave(note.trim() || null, outcome)}
          >
            {t("jobs.sheet.reject")}
          </ActionButton>
        </div>
      }
    >
      <div className="app-stack">
        <Field label={t("jobs.sheet.rejectOutcome")}>
          <Select
            value={outcome}
            onChange={(e) => setOutcome(e.target.value as "cancel" | "back_to_new")}
            options={[
              { value: "back_to_new", label: t("jobs.sheet.rejectBack") },
              { value: "cancel", label: t("jobs.sheet.rejectCancel") },
            ]}
          />
        </Field>
        <Field label={t("jobs.sheet.note")}>
          <Input value={note} maxLength={500} onChange={(e) => setNote(e.target.value)} />
        </Field>
        <ErrorList errors={errors} />
      </div>
    </Dialog>
  );
}

function DecideCancelDialog({
  isOwn,
  busy,
  errors,
  onClose,
  onDecide,
}: {
  /** They asked for it themselves: they can keep the order, and someone else approves (DL-5922). */
  isOwn: boolean;
  busy: boolean;
  errors: JobsErrorKey[];
  onClose: () => void;
  onDecide: (approve: boolean, note: string | null) => Promise<unknown> | void;
}) {
  const [note, setNote] = useState("");
  return (
    <Dialog
      open
      title={t("jobs.sheet.decideTitle")}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <ActionButton
            variant="ghost"
            disabled={busy}
            onAction={() => onDecide(false, note.trim() || null)}
          >
            {t("jobs.sheet.keepJob")}
          </ActionButton>
          {isOwn ? null : (
            <ActionButton
              variant="danger"
              disabled={busy}
              onAction={() => onDecide(true, note.trim() || null)}
            >
              {t("jobs.sheet.approveCancel")}
            </ActionButton>
          )}
        </div>
      }
    >
      <div className="app-stack">
        {isOwn ? <p>{t("jobs.errors.own_request")}</p> : null}
        <Field label={t("jobs.sheet.note")}>
          <Input value={note} maxLength={300} onChange={(e) => setNote(e.target.value)} />
        </Field>
        <ErrorList errors={errors} />
      </div>
    </Dialog>
  );
}
