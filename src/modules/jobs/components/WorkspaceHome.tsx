"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Badge, Button, Dialog, Icon, Input, PageHeader, Select, Tabs } from "@/core/ui";
import { Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatClockTime } from "@/core/dates";
import { Field } from "@/modules/customers/components/Field";
import {
  PENDING_URGENT_MINUTES,
  groupBoard,
  type Board,
  type BoardJob,
  type BranchOption,
  type DuplicateJob,
  type JobsErrorKey,
  type QuickButton,
  type WorkspaceOption,
} from "../model";
import { LiveTimer, ServerClock, useServerNow } from "./LiveTimer";
import { DuplicateWarning } from "./DuplicateWarning";
import { ErrorList } from "./ErrorList";

export interface WorkspaceHomeActions {
  refresh: (input: { workspaceId: string; branchId: string | null }) => Promise<Board | null>;
  confirm: (
    jobId: string,
  ) => Promise<{ ok: true; data: undefined } | { ok: false; errors: JobsErrorKey[] }>;
  quickEntry: (input: {
    buttonId: string;
    branchId: string;
    mobile: string | null;
    isNumberPending: boolean;
    customerName: string | null;
    duplicateReason?: string | null;
  }) => Promise<
    | { ok: true; data: { jobs: Array<{ id: string; job_number: string }> } }
    | { ok: false; errors: JobsErrorKey[]; duplicates?: DuplicateJob[] }
  >;
}

const POLL_MS = 15_000;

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
  actions: WorkspaceHomeActions;
}) {
  const router = useRouter();
  const [board, setBoard] = useState(initialBoard);
  const [refreshing, setRefreshing] = useState(false);
  const [newLeads, setNewLeads] = useState(0);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const [notice, setNotice] = useState<string | null>(null);
  const [quick, setQuick] = useState<QuickButton | null>(null);
  const seen = useRef(new Set(initialBoard.jobs.filter((j) => j.is_pending_lead).map((j) => j.id)));

  const workspace = workspaces.find((w) => w.id === workspaceId)!;
  const { pending, columns } = useMemo(() => groupBoard(board), [board]);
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

  // Keeps the board live: every 15 seconds, and at once when the tab comes back into view.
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
    router.push(`/jobs?${q.toString()}`);
  };

  const confirm = async (job: BoardJob) => {
    setErrors([]);
    const r = await actions.confirm(job.id);
    if (!r.ok) setErrors(r.errors);
    else setNotice(t("jobs.home.confirmed", { number: job.job_number }));
    await refresh();
  };

  return (
    <ServerClock serverTime={board.server_time}>
      <div className="app-stack jobs-home">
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
              <Button variant="secondary" onClick={() => void refresh()} disabled={refreshing}>
                {refreshing ? t("jobs.home.refreshing") : t("jobs.home.refresh")}
              </Button>
              {canCreate ? (
                <Link className="jobs-link-button" href={`/jobs/new?w=${workspaceId}`}>
                  <Icon name="plus" size={16} />
                  <span>{t("jobs.home.newEntry")}</span>
                </Link>
              ) : null}
            </div>
          }
          tabs={
            workspaces.length > 1 ? (
              <Tabs
                items={workspaces.map((w) => ({ id: w.id, label: w.name }))}
                value={workspaceId}
                onChange={(id) => go(id, branchId)}
              />
            ) : undefined
          }
        />

        {wsBranches.length > 1 ? (
          <div className="jobs-filter">
            <Field label={t("jobs.home.branch")}>
              <Select
                value={branchId ?? ""}
                onChange={(e) => go(workspaceId, e.target.value || null)}
                options={[
                  { value: "", label: t("jobs.home.allBranches") },
                  ...wsBranches.map((b) => ({ value: b.id, label: b.name })),
                ]}
              />
            </Field>
          </div>
        ) : null}

        {newLeads > 0 ? (
          <div className="jobs-alert" role="alert">
            <Icon name="bell" size={20} />
            <span>{t("jobs.home.newLeadAlert", { count: newLeads })}</span>
            <Button variant="ghost" size="sm" onClick={() => setNewLeads(0)}>
              {t("jobs.home.dismiss")}
            </Button>
          </div>
        ) : null}
        {notice ? (
          <p className="jobs-notice" role="status">
            {notice}
          </p>
        ) : null}
        <ErrorList errors={errors} />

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

        {workspace.isPendingLeadsOn || pending.length ? (
          <section className="jobs-pending" aria-labelledby="jobs-pending-title">
            <h2 id="jobs-pending-title" className="jobs-pending__title">
              <Icon name="alert" size={20} />
              <span>{t("jobs.home.pendingTitle")}</span>
              <span className="jobs-pending__count">{pending.length}</span>
            </h2>
            {pending.length === 0 ? (
              <p className="jobs-muted">{t("jobs.home.pendingEmpty")}</p>
            ) : (
              <ol className="jobs-pending__list">
                {pending.map((j, i) => (
                  <PendingCard
                    key={j.id}
                    job={j}
                    rank={i + 1}
                    timeZone={timeZone}
                    canConfirm={canConfirm}
                    onConfirm={() => void confirm(j)}
                  />
                ))}
              </ol>
            )}
          </section>
        ) : null}

        <div className="jobs-stages">
          {columns.map((c) => (
            <section
              key={c.stage.id}
              className="jobs-stage"
              aria-labelledby={`stage-${c.stage.id}`}
              data-colour={c.stage.colour ?? undefined}
            >
              <h2 id={`stage-${c.stage.id}`} className="jobs-stage__title">
                <span>{c.stage.name}</span>
                <span className="jobs-stage__count">{c.jobs.length}</span>
              </h2>
              {c.jobs.length === 0 ? (
                <p className="jobs-muted">{t("jobs.home.stageEmpty")}</p>
              ) : (
                <ul className="jobs-stage__list">
                  {c.jobs.map((j) => (
                    <JobCard key={j.id} job={j} />
                  ))}
                </ul>
              )}
            </section>
          ))}
        </div>

        {quick && entryBranch ? (
          <QuickEntryDialog
            button={quick}
            branchId={entryBranch}
            onClose={() => setQuick(null)}
            onDone={(number) => {
              setQuick(null);
              setNotice(t("jobs.quick.added", { number }));
              void refresh();
            }}
            submit={actions.quickEntry}
          />
        ) : null}
      </div>
    </ServerClock>
  );
}

function PendingCard({
  job,
  rank,
  timeZone,
  canConfirm,
  onConfirm,
}: {
  job: BoardJob;
  rank: number;
  timeZone: string;
  canConfirm: boolean;
  onConfirm: () => void;
}) {
  const now = useServerNow();
  const urgent = now - new Date(job.entered_at).getTime() > PENDING_URGENT_MINUTES * 60_000;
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
          <span className="jobs-lead__name">
            {job.is_number_pending ? t("jobs.card.numberPending") : (job.customer_name ?? "")}
          </span>
        </div>
        <p className="jobs-lead__needs">{job.needs_text}</p>
        <p className="jobs-muted" suppressHydrationWarning>
          {t("jobs.card.enteredAt", { time: formatClockTime(new Date(job.entered_at), timeZone) })}
        </p>
      </div>
      <div className="jobs-lead__side">
        <LiveTimer
          since={job.entered_at}
          label={t("jobs.card.waiting")}
          className="jobs-timer jobs-timer--big"
        />
        {canConfirm ? (
          <Button variant="primary" icon={<Icon name="check" size={16} />} onClick={onConfirm}>
            {t("jobs.home.confirm")}
          </Button>
        ) : null}
      </div>
    </li>
  );
}

function JobCard({ job }: { job: BoardJob }) {
  return (
    <li className="jobs-card">
      <div className="jobs-card__head">
        <Link href={`/jobs/${job.id}`} className="jobs-number">
          {job.job_number}
        </Link>
        <span className="jobs-card__name">
          {job.is_number_pending ? t("jobs.card.numberPending") : (job.customer_name ?? "")}
        </span>
      </div>
      <p className="jobs-card__needs">{job.needs_text}</p>
      <div className="jobs-card__timers">
        <LiveTimer since={job.entered_at} label={t("jobs.card.sinceEntry")} />
        <LiveTimer since={job.stage_changed_at} label={t("jobs.card.inStage")} />
      </div>
      <div className="jobs-card__tags">
        {job.assigned_name ? (
          <Badge tone="neutral" dot={false}>
            {job.assigned_name}
          </Badge>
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
    </li>
  );
}

function QuickEntryDialog({
  button,
  branchId,
  onClose,
  onDone,
  submit,
}: {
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
  const [duplicates, setDuplicates] = useState<DuplicateJob[]>([]);
  const send = async (duplicateReason: string | null = null) => {
    setBusy(true);
    setErrors([]);
    const r = await submit({
      buttonId: button.id,
      branchId,
      mobile: numberPending ? null : mobile.replace(/[^\d+]/g, ""),
      isNumberPending: numberPending,
      customerName: name.trim() || null,
      duplicateReason,
    });
    setBusy(false);
    if (r.ok) onDone(r.data.jobs[0]?.job_number ?? "");
    else if (r.duplicates?.length) setDuplicates(r.duplicates);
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
          <Button
            variant="primary"
            disabled={busy || duplicates.length > 0}
            onClick={() => void send()}
          >
            {t("jobs.quick.save")}
          </Button>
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
            <Input
              type="tel"
              inputMode="tel"
              mono
              autoFocus
              value={mobile}
              onChange={(e) => setMobile(e.target.value)}
            />
          </Field>
        )}
        <ErrorList errors={errors} />
        {duplicates.length ? (
          <DuplicateWarning
            duplicates={duplicates}
            busy={busy}
            onBack={() => setDuplicates([])}
            onContinue={(reason) => void send(reason)}
          />
        ) : null}
      </div>
    </Dialog>
  );
}
