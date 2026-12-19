"use client";
import type { WithKey } from "@/core/idempotency/keyed";
import { keyed } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { Badge, Button, Dialog, Icon, Input, PageHeader, Select } from "@/core/ui";
import { ActionButton, Toggle, toast, useSoftNavigate } from "@/core/ui";
import { t } from "@/core/i18n";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { Field } from "@/modules/customers/components/Field";
import { Segmented } from "@/modules/customers/components/Segmented";
import {
  boardView,
  groupBoard,
  isDelayed,
  type Board,
  type BoardJob,
  type BranchOption,
  type CancelCategory,
  type DuplicateJob,
  type JobsErrorKey,
  type QuickButton,
  type WorkspaceOption,
} from "../model";
import { LiveTimer, ServerClock, useServerNow } from "./LiveTimer";
import { DuplicateWarning } from "./DuplicateWarning";
import { PendingLeadCard, type PendingLeadActions } from "./PendingLeadCard";
import { ErrorList } from "./ErrorList";
import { useSoftRefresh } from "@/core/shell/soft-refresh";

export interface WorkspaceHomeActions extends PendingLeadActions {
  /** The Owner switches the Delivered column on or off for this workspace. */
  setDeliveredColumn?: WithKey<
    (input: {
      workspaceId: string;
      on: boolean;
    }) => Promise<{ ok: true; data: undefined } | { ok: false; errors: JobsErrorKey[] }>
  >;
  refresh: (input: { workspaceId: string; branchId: string | null }) => Promise<Board | null>;
  confirm: WithKey<
    (
      jobId: string,
    ) => Promise<{ ok: true; data: undefined } | { ok: false; errors: JobsErrorKey[] }>
  >;
  quickEntry: WithKey<
    (input: {
      buttonId: string;
      branchId: string;
      mobile: string | null;
      isNumberPending: boolean;
      customerName: string | null;
      duplicateReason?: string | null;
    }) => Promise<
      | { ok: true; data: { jobs: Array<{ id: string; job_number: string }> } }
      | { ok: false; errors: JobsErrorKey[]; duplicates?: DuplicateJob[] }
    >
  >;
}

// Every 30 seconds while the tab is in view (slow-clicks audit, DL-2831). The bell still checks for
// new pending leads every 30 seconds even in a hidden tab.
const POLL_MS = 30_000;

type BoardFilter = "all" | "delayed" | "mine";

/**
 * The workspace home (Ibrahim's requirements 2 to 5): pending leads first and largest, oldest on
 * top, each with a live "waiting" timer; then every open stage side by side, wrapping onto the
 * next row instead of scrolling sideways. Completed and cancelled jobs are not shown.
 */
export function WorkspaceHome({
  workspaces,
  branches,
  buttons,
  workspaceId,
  branchId,
  initialBoard,
  timeZone,
  canCreate,
  canConfirm,
  canCancel = false,
  canSwitchDelivered = false,
  countryCode = "+91",
  categories = [],
  actions,
}: {
  workspaces: WorkspaceOption[];
  branches: BranchOption[];
  buttons: QuickButton[];
  workspaceId: string;
  branchId: string | null;
  initialBoard: Board;
  timeZone: string;
  canCreate: boolean;
  canConfirm: boolean;
  canCancel?: boolean;
  /** The Owner may switch the Delivered column off for the workspace. */
  canSwitchDelivered?: boolean;
  countryCode?: string;
  categories?: CancelCategory[];
  actions: WorkspaceHomeActions;
}) {
  const [switching, go_] = useSoftNavigate();
  const [board, setBoard] = useState(initialBoard);
  const [refreshing, setRefreshing] = useState(false);
  const [newLeads, setNewLeads] = useState(0);
  const [quick, setQuick] = useState<QuickButton | null>(null);
  const seen = useRef(new Set(initialBoard.jobs.filter((j) => j.is_pending_lead).map((j) => j.id)));

  const workspace = workspaces.find((w) => w.id === workspaceId)!;
  const { pending } = useMemo(() => groupBoard(board), [board]);
  const wsBranches = branches.filter((b) => workspace.branchIds.includes(b.id));
  const entryBranch = branchId ?? (wsBranches.length === 1 ? wsBranches[0]!.id : null);
  const myButtons = buttons.filter(
    (b) => b.workspaceId === workspaceId && (!entryBranch || b.branchIds.includes(entryBranch)),
  );

  const refresh = useCallback(async () => {
    setRefreshing(true);
    const next = await actions.refresh({ workspaceId, branchId }).catch(() => null);
    setRefreshing(false);
    if (!next) return;
    const fresh = next.jobs.filter((j) => j.is_pending_lead && !seen.current.has(j.id));
    for (const j of next.jobs) if (j.is_pending_lead) seen.current.add(j.id);
    if (fresh.length) setNewLeads((n) => n + fresh.length);
    setBoard(next);
  }, [actions, workspaceId, branchId]);

  // The top-bar Refresh re-reads the board at once (standard 6.1 section 9.5).
  useSoftRefresh(refresh);

  // Keeps the board live: every 30 seconds while in view, and at once when the tab comes back into view.
  useEffect(() => {
    const id = window.setInterval(() => {
      if (document.visibilityState === "visible") void refresh();
    }, POLL_MS);
    const onVisible = () => document.visibilityState === "visible" && void refresh();
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      window.clearInterval(id);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [refresh]);

  // The browser tab shows how many leads are waiting, so it is seen from any other tab.
  useEffect(() => {
    const base = document.title.replace(/^\(\d+\) /, "");
    document.title = pending.length ? `(${pending.length}) ${base}` : base;
  }, [pending.length]);

  const go = (w: string, b: string | null) => {
    const q = new URLSearchParams({ w });
    if (b) q.set("b", b);
    go_(`/jobs?${q.toString()}`);
  };

  // Results float over the page (section 25.2); errors stay until closed.
  const showErrors = (errs: JobsErrorKey[]) =>
    toast.error(errs.map((e) => t(`jobs.errors.${e}`)).join(" "));

  const confirm = async (job: BoardJob) => {
    const r = await keyed(actions.confirm)(job.id);
    if (!r.ok) showErrors(r.errors);
    else toast.success(t("jobs.home.confirmed", { number: job.job_number }));
    await refresh();
  };

  // New leads float over the page until closed; they never push the board down (section 25.2).
  const newLeadsToast = useRef<number | null>(null);
  useEffect(() => {
    if (newLeadsToast.current !== null) toast.dismiss(newLeadsToast.current);
    newLeadsToast.current =
      newLeads > 0
        ? toast.info(t("jobs.home.newLeadAlert", { count: newLeads }), {
            duration: 0,
            onClose: () => setNewLeads(0),
          })
        : null;
  }, [newLeads]);
  useEffect(
    () => () => {
      if (newLeadsToast.current !== null) toast.dismiss(newLeadsToast.current);
    },
    [],
  );

  // Pending leads as a slim strip between the board's filters and its columns, like the approved
  // prototype (DL-2120): still above every stage, oldest first, each with its big live timer.
  const pendingStrip =
    workspace.isPendingLeadsOn || pending.length ? (
      <section className="jobs-pending" aria-labelledby="jobs-pending-title">
        <h2 id="jobs-pending-title" className="jobs-pending__title">
          <span className="look-dot" aria-hidden="true" />
          <span>{t("jobs.home.pendingTitle")}</span>
          <span className="jobs-pending__count">{pending.length}</span>
        </h2>
        {pending.length === 0 ? (
          <p className="jobs-muted">{t("jobs.home.pendingEmpty")}</p>
        ) : (
          <ol className="jobs-pending__list">
            {pending.map((j, i) => (
              <PendingLeadCard
                key={j.id}
                job={j}
                rank={i + 1}
                workspaceName={workspace.name}
                timeZone={timeZone}
                countryCode={countryCode}
                canConfirm={canConfirm}
                canCancel={canCancel}
                categories={categories}
                onConfirm={() => confirm(j)}
                onChanged={(message) => {
                  if (message) toast.success(message);
                  void refresh();
                }}
                actions={actions}
              />
            ))}
          </ol>
        )}
      </section>
    ) : null;

  return (
    <ServerClock serverTime={board.server_time}>
      <div className="app-stack jobs-home hd-live" data-refreshing={switching || undefined}>
        <PageHeader
          title={workspace.name}
          breadcrumbs={[t("jobs.nav.group")]}
          meta={
            <span className="jobs-muted">
              {t("jobs.home.summary", {
                open: board.jobs.length - pending.length,
                done: board.completed_today,
              })}
            </span>
          }
          actions={
            <div className="jobs-actions">
              {/* The branch choice sits with the buttons, as in the prototype (DL-2013). */}
              {wsBranches.length > 1 ? (
                <Select
                  className="jobs-branch"
                  aria-label={t("jobs.home.branch")}
                  value={branchId ?? ""}
                  onChange={(e) => go(workspaceId, e.target.value || null)}
                  options={[
                    { value: "", label: t("jobs.home.allBranches") },
                    ...wsBranches.map((b) => ({ value: b.id, label: b.name })),
                  ]}
                />
              ) : null}
              <ActionButton
                variant="secondary"
                busy={refreshing}
                busyLabel={t("jobs.home.refreshing")}
                doneLabel={false}
                onAction={refresh}
              >
                {t("jobs.home.refresh")}
              </ActionButton>
              {canCreate ? (
                <Link className="jobs-link-button" href={`/jobs/new?w=${workspaceId}`}>
                  <Icon name="plus" size={16} />
                  <span>{t("jobs.home.newEntry")}</span>
                </Link>
              ) : null}
            </div>
          }
          // Each workspace is its own row under Workspace home in the left menu, not a tab here
          // (Ibrahim, 3 Dec 2026, DL-2001).
        />

        {canCreate && myButtons.length && entryBranch ? (
          <div className="jobs-quick" aria-label={t("jobs.quick.title")}>
            {myButtons.map((b) => (
              <button
                key={b.id}
                type="button"
                className="jobs-quick__btn hd-focusable"
                data-colour={b.colour}
                onClick={() => setQuick(b)}
              >
                <Icon name="bolt" size={16} />
                <span>{b.label}</span>
              </button>
            ))}
          </div>
        ) : null}

        <BoardArea
          board={board}
          workspaceId={workspaceId}
          canSwitchDelivered={canSwitchDelivered}
          pendingStrip={pendingStrip}
          onSwitchDelivered={async (on) => {
            if (!actions.setDeliveredColumn) return;
            const r = await keyed(actions.setDeliveredColumn)({ workspaceId, on });
            if (!r.ok) showErrors(r.errors);
            await refresh();
          }}
        />

        {quick && entryBranch ? (
          <QuickEntryDialog
            countryCode={countryCode}
            button={quick}
            branchId={entryBranch}
            onClose={() => setQuick(null)}
            onDone={(number) => {
              setQuick(null);
              toast.success(t("jobs.quick.added", { number }));
              void refresh();
            }}
            submit={actions.quickEntry}
          />
        ) : null}
      </div>
    </ServerClock>
  );
}

/** Two letters for the staff circle on a card: first letters of the first two words. */
function initials(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  return parts
    .slice(0, 2)
    .map((p) => p[0]!.toUpperCase())
    .join("");
}

/**
 * One order on the board at the prototype's density (DL-2122): number and red flags on a small top
 * line, the customer's name, what is needed, both live timers as two tiles, and a footer with who
 * it is assigned to and its other tags.
 */
function JobCard({ job, delayed = false }: { job: BoardJob; delayed?: boolean }) {
  const hasFooter = !!job.assigned_name || job.cancel_requested || job.is_deferred || !!job.trip_id;
  return (
    <li
      className="jobs-card"
      data-urgent={job.is_urgent ? "true" : undefined}
      data-delayed={delayed ? "true" : undefined}
    >
      <div className="jobs-card__head">
        <Link href={`/jobs/${job.id}`} className="jobs-number">
          {job.job_number}
        </Link>
        {delayed || job.is_urgent ? (
          <span className="jobs-card__flags">
            {delayed ? (
              <Badge tone="danger" glyph={<Icon name="clock" size={12} />}>
                {t("jobs.card.delayed")}
              </Badge>
            ) : null}
            {job.is_urgent ? (
              <Badge tone="danger" glyph={<Icon name="bolt" size={12} />}>
                {t("jobs.card.urgent")}
              </Badge>
            ) : null}
          </span>
        ) : null}
      </div>
      <p className="jobs-card__name">
        {job.is_number_pending ? t("jobs.card.numberPending") : (job.customer_name ?? "")}
      </p>
      <p className="jobs-card__needs">{job.needs_text}</p>
      <div className="jobs-card__timers">
        <LiveTimer since={job.entered_at} label={t("jobs.card.sinceEntry")} />
        <LiveTimer since={job.stage_changed_at} label={t("jobs.card.inStage")} />
      </div>
      {hasFooter ? (
        <div className="jobs-card__tags">
          {job.assigned_name ? (
            <span className="jobs-card__staff">
              <span className="jobs-card__avatar" aria-hidden="true">
                {initials(job.assigned_name)}
              </span>
              <span className="jobs-card__staff-name">{job.assigned_name}</span>
            </span>
          ) : null}
          {job.cancel_requested ? (
            <Badge tone="danger" glyph={<Icon name="x" size={12} />}>
              {t("jobs.card.cancelRequested")}
            </Badge>
          ) : null}
          {job.is_deferred ? (
            <Badge tone="warn" glyph={<Icon name="clock" size={12} />}>
              {t("jobs.card.deferred", { date: job.call_back_on ?? "" })}
            </Badge>
          ) : null}
          {job.trip_id ? (
            <Badge tone="info" glyph={<Icon name="truck" size={12} />}>
              {t("jobs.card.trip")}
            </Badge>
          ) : null}
        </div>
      ) : null}
    </li>
  );
}

/**
 * The workspace board (Ibrahim, 1 Dec 2026): one column per stage in the workspace's own order, the
 * first stage larger because it holds the first entries, and a Delivered column at the end that the
 * Owner can switch off. One single-choice filter row above it, then the pending-lead strip; every
 * card shows both live timers.
 */
function BoardArea({
  board,
  workspaceId,
  canSwitchDelivered,
  pendingStrip,
  onSwitchDelivered,
}: {
  board: Board;
  workspaceId: string;
  canSwitchDelivered: boolean;
  pendingStrip: ReactNode;
  onSwitchDelivered: (on: boolean) => Promise<void>;
}) {
  const now = useServerNow();
  // One single-choice row instead of two switches (DL-2121): All, Delayed only or Mine.
  const [filter, setFilter] = useState<BoardFilter>("all");
  const [switching, setSwitching] = useState(false);
  const view = useMemo(
    () => boardView(board, { delayedOnly: filter === "delayed", myOnly: filter === "mine" }, now),
    [board, filter, now],
  );
  const deliveredOn = board.is_delivered_column_on !== false;
  return (
    <section className="jobs-board" aria-label={t("jobs.board.title")}>
      <div className="jobs-board__bar">
        <Segmented<BoardFilter>
          label={t("jobs.board.filter")}
          value={filter}
          onChange={setFilter}
          options={[
            { value: "all", label: t("jobs.board.all") },
            {
              value: "delayed",
              label: t("jobs.board.delayedOnlyCount", { count: view.delayedCount }),
            },
            { value: "mine", label: t("jobs.board.mine") },
          ]}
        />
        {canSwitchDelivered ? (
          <Toggle
            id={`delivered-${workspaceId}`}
            checked={deliveredOn}
            disabled={switching}
            onChange={(on) => {
              setSwitching(true);
              void onSwitchDelivered(on).finally(() => setSwitching(false));
            }}
            label={t("jobs.board.showDelivered")}
            hint={t("jobs.board.showDeliveredHint")}
          />
        ) : null}
      </div>
      {pendingStrip}
      <div className="jobs-stages">
        {view.columns.map((c) => (
          <section
            key={c.stage.id}
            className="jobs-stage"
            data-kind={c.kind}
            aria-labelledby={`stage-${c.stage.id}`}
            data-colour={c.stage.colour ?? undefined}
          >
            <h2 id={`stage-${c.stage.id}`} className="jobs-stage__title">
              <span>{c.stage.name}</span>
              <span className="jobs-stage__count">{c.jobs.length}</span>
            </h2>
            {c.kind === "first" ? (
              <p className="jobs-stage__hint">{t("jobs.board.firstHint")}</p>
            ) : null}
            {c.kind === "delivered" ? (
              <p className="jobs-stage__hint">{t("jobs.board.deliveredHint")}</p>
            ) : null}
            {c.jobs.length === 0 ? (
              <p className="jobs-muted">{t("jobs.home.stageEmpty")}</p>
            ) : (
              <ul className="jobs-stage__list">
                {c.jobs.map((j) => (
                  <JobCard key={j.id} job={j} delayed={isDelayed(j, now)} />
                ))}
              </ul>
            )}
          </section>
        ))}
      </div>
    </section>
  );
}

function QuickEntryDialog({
  button,
  branchId,
  onClose,
  onDone,
  submit,
  countryCode,
}: {
  countryCode: string;
  button: QuickButton;
  branchId: string;
  onClose: () => void;
  onDone: (jobNumber: string) => void;
  submit: WorkspaceHomeActions["quickEntry"];
}) {
  const [mobile, setMobile] = useState("");
  const [numberPending, setNumberPending] = useState(false);
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const [duplicates, setDuplicates] = useState<DuplicateJob[] | null>(null);
  const send = async (duplicateReason: string | null = null) => {
    setBusy(true);
    setErrors([]);
    const r = await keyed(submit)({
      buttonId: button.id,
      branchId,
      mobile: numberPending ? null : mobile.replace(/[^\d+]/g, ""),
      isNumberPending: numberPending,
      customerName: name.trim() || null,
      duplicateReason,
    });
    setBusy(false);
    if (r.ok) onDone(r.data.jobs[0]?.job_number ?? "");
    else if (r.duplicates) setDuplicates(r.duplicates);
    else setErrors(r.errors);
  };
  return (
    <Dialog
      open
      title={button.label}
      description={t("jobs.quick.description")}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("jobs.common.close")}
          </Button>
          <ActionButton
            variant="primary"
            disabled={duplicates !== null}
            busy={busy}
            onAction={() => send()}
            doneLabel={false}
          >
            {t("jobs.quick.save")}
          </ActionButton>
        </div>
      }
    >
      <div className="app-stack">
        <Toggle
          checked={numberPending}
          onChange={setNumberPending}
          label={t("jobs.entry.numberPending")}
          hint={t("jobs.entry.numberPendingHint")}
        />
        {numberPending ? (
          <Field label={t("jobs.entry.customerName")}>
            <Input value={name} maxLength={120} onChange={(e) => setName(e.target.value)} />
          </Field>
        ) : (
          <Field label={t("jobs.entry.mobile")} required>
            <PhoneInput autoFocus value={mobile} defaultCode={countryCode} onChange={setMobile} />
          </Field>
        )}
        <ErrorList errors={errors} />
        {duplicates ? (
          <DuplicateWarning
            duplicates={duplicates}
            busy={busy}
            onBack={() => setDuplicates(null)}
            onContinue={(reason) => void send(reason)}
          />
        ) : null}
      </div>
    </Dialog>
  );
}
