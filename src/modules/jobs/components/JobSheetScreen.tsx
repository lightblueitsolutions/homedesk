"use client";
import { openStored } from "@/core/ui/no-connection";
import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useEffect, useState, type ReactNode } from "react";
import {
  ActionButton,
  Badge,
  Button,
  Icon,
  PageHeader,
  StageTrack,
  toast,
  useRefreshAndWait,
} from "@/core/ui";
import { t } from "@/core/i18n";
import {
  fieldBoxId,
  missingFields,
  stageMoves,
  type CancelCategory,
  type JobsErrorKey,
  type JobsResult,
  type Sheet,
  type SheetField,
  type SheetStage,
} from "../model";
import { CustomField, fillFirst, openFieldBox, useNeededFields } from "./CustomField";
import { FlagChips } from "@/modules/customers/components/FlagChips";
import { showExtraCharge, type JobExtras } from "../extras";
import {
  CustomerPanel,
  Panel,
  RequestPanel,
  SheetNotices,
  VerificationBox,
  photoState,
  stageState,
} from "./SheetPanels";
import type { JobSheetActions, SheetCollect, SheetPermissions } from "./sheet-actions";
import { OrderTimers, ServerClock } from "./LiveTimer";
import type { MissedKind } from "../entry-extras";
import type { RequestParts, RequestPatch, SavedAddress } from "./EditRequest";
import { ORDER_PHOTO_MAX, savePhotoDetail, uploadForm } from "../direct-upload";
import type { CodeCancelActions } from "@/modules/sms-options/ui/CodeCancelDialog";
import "@/modules/sms-options/ui/sms-options.css";
import "@/core/address/address.css";
import { laterPart, laterWindow } from "@/core/ui/later";

// The windows that open on a press come after the page (DL-6240).
const sheet = () => import("./SheetDialogs");
const JobHistory = laterPart(() => import("./JobHistory").then((m) => m.JobHistory));
const JobNotesPanel = laterPart(() => import("./JobNotesPanel").then((m) => m.JobNotesPanel));
const FilesPanel = laterPart(() => import("./SheetFiles").then((m) => m.FilesPanel));
const UploadForm = laterPart(() => import("./SheetFiles").then((m) => m.UploadForm));
const DecideCancelDialog = laterWindow(() => sheet().then((m) => m.DecideCancelDialog));
const ReasonDialog = laterWindow(() => sheet().then((m) => m.ReasonDialog));
const RejectDialog = laterWindow(() => sheet().then((m) => m.RejectDialog));
const RemoveDialog = laterWindow(() => import("./RemoveDialog").then((m) => m.RemoveDialog));
const EditRequestDialog = laterWindow(() =>
  import("./EditRequest").then((m) => m.EditRequestDialog),
);
const CategoryCancelDialog = laterWindow(() =>
  import("./PendingLeadCard").then((m) => m.CancelDialog),
);
const CodeCancelDialog = laterWindow(() =>
  import("@/modules/sms-options/ui/CodeCancelDialog").then((m) => m.CodeCancelDialog),
);
const CollectDialog = laterWindow(() =>
  import("@/modules/money/components/CollectDialog").then((m) => m.CollectDialog),
);

type Done = JobsResult<unknown>;

/** Money reasons a job cannot be completed: the collect window asks for them instead. */
const MONEY_BLOCKERS = new Set(["invoice_missing", "balance_due"]);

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
  const held = sheet.stages.find((s) => s.id === sheet.held_from_stage_id) ?? null;
  const moves = stageMoves(sheet.stages, job.stage_id, held?.id);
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

  const openFile = (path: string) => void openStored(() => actions.fileLink(path));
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
  const place = held ?? current;
  const isOut = sheet.stages.some(
    (s) => s.tag === "dispatched" && place && s.sort_order <= place.sort_order,
  );
  // A company may have several stages of this kind: the first sends the order out, the later ones
  // are plain moves, open once there is a crew.
  const sendOut = isOut ? undefined : moves.forward.find((s) => s.tag === "dispatched");
  const forward = moves.forward.filter(
    (s) => s === held || s.tag !== "dispatched" || (can.dispatch && (s === sendOut || crewReady)),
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

        <SheetNotices created={created} missed={missed} unlinked={unlinked} heldUp={heldUp} />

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
                  state: stageState(s, current, job.completed_at !== null, held),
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
                          : t(s === held ? "jobs.sheet.moveBack" : "jobs.sheet.moveTo", {
                              stage: s.name,
                            })}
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
          <CustomerPanel
            sheet={sheet}
            countryCode={countryCode}
            busy={busy}
            onAddMobile={(mobile) =>
              run(() =>
                keyedAnswer(
                  actions.setMobile,
                  "JobSheetScreen.setMobile",
                )({ jobId: job.id, mobile }),
              )
            }
          />

          <RequestPanel
            sheet={sheet}
            busy={busy}
            onEdit={
              sheet.can_edit && request
                ? () => {
                    setErrors([]);
                    setDialog("request");
                  }
                : undefined
            }
          />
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

        <FilesPanel
          files={sheet.files}
          busy={busy}
          isBroken={isBroken}
          isArriving={isArriving}
          onOpen={openFile}
          mayRemove={(f) => Boolean(actions.removeFile && extras?.removable_files.includes(f.id))}
          onRemove={(id) => {
            setErrors([]);
            setFileToRemove(id);
            setDialog("removeFile");
          }}
        >
          {!job.cancelled_at ? (
            <UploadForm
              jobId={job.id}
              busy={busy}
              onUpload={(fd) =>
                run(() => uploadForm(actions.prepareUpload, actions.abandonUpload, fd))
              }
            />
          ) : null}
        </FilesPanel>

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
