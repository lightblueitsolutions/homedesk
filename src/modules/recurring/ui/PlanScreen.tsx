"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Badge, Button, Card, PageHeader, toast } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { useFormats } from "@/core/regional/RegionalProvider";
import { formatDialNumber, telHref } from "@/modules/jobs/model";
import {
  MAX_UNANSWERED,
  editedFields,
  problemText,
  repeatText,
  type ComingDate,
  type OpenItem,
  type PlanChange,
  type PlanPage,
  type RecurringErrorKey,
  type RecurringResult,
} from "../model";
import { ApprovalCard, type FileActions } from "./ApprovalCard";
import { CallLines, CallPanel, type SaveCall } from "./CallPanel";
import { Fact } from "./CallScreen";
import { MessageButton, type OpenMessage } from "./MessageButton";
import { ReasonAsk, RecurringErrors, StatusBadge } from "./parts";

export interface PlanActions {
  setState: WithKey<
    (
      planId: string,
      to: "pause" | "resume" | "cancel",
      reason: string,
    ) => Promise<RecurringResult<{ plan_id: string; open_orders?: number }>>
  >;
  changeDate: WithKey<
    (
      planId: string,
      originalOn: string,
      newOn: string | null,
      reason: string,
    ) => Promise<RecurringResult<{ plan_id: string }>>
  >;
  call: SaveCall;
  finish: WithKey<(itemId: string) => Promise<RecurringResult<unknown>>>;
  openMessage: OpenMessage;
  file: FileActions;
}

type Ask =
  { kind: "pause" | "resume" | "cancel" } | { kind: "skip" | "move"; original: string } | null;

/**
 * One recurring order (Phase 2 section 5.5): what was agreed, the coming dates with Skip and Move,
 * the orders it made, the calls, what is left to do, and the whole history.
 */
export function PlanScreen({
  page,
  countryCode,
  timeZone,
  actions,
}: {
  page: PlanPage;
  countryCode: string;
  timeZone: string;
  actions: PlanActions;
}) {
  const router = useRouter();
  const formats = useFormats();
  const [ask, setAsk] = useState<Ask>(null);
  const p = page.plan;
  const c = page.customer;
  const ended = Boolean(p.ended_at);
  const can = page.can_manage;
  const running = p.status === "active";

  const setState = async (to: "pause" | "resume" | "cancel", reason: string) => {
    const r = await keyedAnswer(actions.setState, "PlanScreen.setState")(p.id, to, reason);
    if (r.ok) {
      if (to === "cancel") {
        const n = r.data.open_orders ?? 0;
        toast.success(n ? t("recurring.dialog.stoppedOpen", { n }) : t("recurring.dialog.stopped"));
      }
      router.refresh();
    }
    return r;
  };
  const changeDate = async (original: string, day: string | null, reason: string) => {
    const r = await keyedAnswer(actions.changeDate, "PlanScreen.changeDate")(
      p.id,
      original,
      day,
      reason,
    );
    if (r.ok) router.refresh();
    return r;
  };

  return (
    <div className="cmp">
      <PageHeader
        title={c?.name ?? t("recurring.common.noName")}
        breadcrumbs={[t("recurring.list.title")]}
        meta={
          <>
            <StatusBadge status={p.status} />
            <Badge tone="neutral" dot={false}>
              {t(`recurring.type.${p.plan_type}`)}
            </Badge>
          </>
        }
        actions={
          can && !ended ? (
            <>
              <Link className="cmp-button-link" href={`/recurring/${p.id}/edit`}>
                {t("recurring.plan.edit")}
              </Link>
              <Button
                variant="secondary"
                onClick={() => setAsk({ kind: p.status === "paused" ? "resume" : "pause" })}
              >
                {t(p.status === "paused" ? "recurring.plan.resume" : "recurring.plan.pause")}
              </Button>
              <Button variant="danger" onClick={() => setAsk({ kind: "cancel" })}>
                {t("recurring.plan.stop")}
              </Button>
            </>
          ) : undefined
        }
      />
      {p.status === "paused" && p.pause_kind ? (
        <p className="cmp-notice">{t(`recurring.pauseKind.${p.pause_kind}`)}</p>
      ) : null}
      {!ended && page.unfit && page.unfit !== p.pause_kind ? (
        <p className="cmp-error" role="alert">
          {t(`recurring.unfit.${page.unfit}`)}
        </p>
      ) : null}
      {p.ended_at ? (
        <p className="cmp-notice">
          {[
            t("recurring.plan.ended", { date: formats.date(p.ended_at) }),
            p.declined_reason ? t(`recurring.declinedReason.${p.declined_reason}`) : null,
            (p.declined_reason_text ?? p.end_reason)
              ? t("recurring.plan.why", { reason: p.declined_reason_text ?? p.end_reason ?? "" })
              : null,
            p.call_back_on
              ? t("recurring.list.callBack", { date: formats.date(p.call_back_on) })
              : null,
          ]
            .filter(Boolean)
            .join(" · ")}
        </p>
      ) : null}
      {page.items.length ? <Tasks items={page.items} finish={actions.finish} /> : null}

      <Card title={t("recurring.plan.facts")}>
        <dl className="cmp-facts">
          <Fact label={t("recurring.fields.needs")}>{p.needs_text}</Fact>
          <Fact label={t("recurring.fields.repeats")}>{repeatText(p)}</Fact>
          <Fact label={t("recurring.fields.firstOn")}>{formats.weekday(p.first_on)}</Fact>
          <Fact label={t("recurring.fields.endsOn")}>{formats.weekday(p.ends_on)}</Fact>
          <Fact label={t("recurring.fields.daysAhead")}>
            {p.days_ahead
              ? t("recurring.plan.ahead", { n: p.days_ahead })
              : t("recurring.plan.dayBefore")}
          </Fact>
          {c ? (
            <Fact label={t("recurring.fields.customer")}>
              <Link className="cmp-link" href={`/customers/${c.id}`}>
                {c.name ?? t("recurring.common.noName")}
              </Link>
            </Fact>
          ) : null}
          {c?.mobile ? (
            <Fact label={t("recurring.fields.phone")}>
              <a className="rec-phone" href={telHref(c.mobile, countryCode)}>
                {formatDialNumber(c.mobile)}
              </a>
            </Fact>
          ) : null}
          {page.person_name ? (
            <Fact label={t("recurring.fields.person")}>{page.person_name}</Fact>
          ) : null}
          <Fact label={t("recurring.fields.address")}>
            {page.address
              ? [page.address.address_text, page.address.landmark, page.address.pin_code]
                  .filter(Boolean)
                  .join(", ")
              : t("recurring.plan.noAddress")}
          </Fact>
          <Fact label={t("recurring.fields.workspace")}>
            {[page.workspace_name, page.branch_name].filter(Boolean).join(" · ")}
          </Fact>
          {p.expected_amount !== null ? (
            <Fact label={t("recurring.fields.amount")}>{formats.money(p.expected_amount)}</Fact>
          ) : null}
          {page.signed_by ? (
            <Fact label={t("recurring.fields.signedBy")}>{page.signed_by}</Fact>
          ) : null}
          {p.confirmed_at ? (
            <Fact label={t("recurring.fields.status")}>
              {t("recurring.plan.confirmedOn", { date: formats.date(p.confirmed_at) })}
            </Fact>
          ) : null}
          {p.approval_note ? (
            <Fact label={t("recurring.fields.approvalNote")}>{p.approval_note}</Fact>
          ) : null}
        </dl>
        {!ended && p.unreachable_in_row > 0 && p.unreachable_in_row < MAX_UNANSWERED ? (
          <p className="cmp-notice">
            {t("recurring.plan.unanswered", { n: p.unreachable_in_row })}
          </p>
        ) : null}
      </Card>

      {ended ? null : (
        <Card title={t("recurring.plan.coming")}>
          <div className="rec-stack">
            {running ? null : (
              <p className="cmp-muted">
                {t(
                  p.status === "paused"
                    ? "recurring.plan.comingPaused"
                    : "recurring.plan.comingWait",
                )}
              </p>
            )}
            {page.coming.length ? (
              <div>
                {page.coming.map((d) => (
                  <Coming
                    key={d.original_on}
                    date={d}
                    can={can}
                    ask={(kind) => setAsk({ kind, original: d.original_on })}
                  />
                ))}
              </div>
            ) : (
              <p className="cmp-muted">{t("recurring.plan.comingEmpty")}</p>
            )}
            {page.more > 0 ? (
              <p className="cmp-muted">{t("recurring.plan.comingMore", { n: page.more })}</p>
            ) : null}
          </div>
        </Card>
      )}

      <Card title={t("recurring.plan.orders")}>
        {page.orders.length ? (
          page.orders.map((o) => (
            <div key={o.id} className="rec-line">
              <span className="rec-line__main">
                <Link className="cmp-link" href={`/jobs/${o.id}`}>
                  {o.job_number}
                </Link>
                <span className="cmp-muted">
                  {o.requested_on === o.planned_on
                    ? t("recurring.plan.orderFor", { date: formats.weekday(o.requested_on) })
                    : t("recurring.plan.orderMoved", {
                        date: formats.weekday(o.requested_on),
                        original: formats.weekday(o.planned_on),
                      })}
                </span>
              </span>
              <span>
                {o.cancelled_at
                  ? t("recurring.plan.orderCancelled")
                  : o.completed_at
                    ? t("recurring.plan.orderDone")
                    : o.stage}
              </span>
            </div>
          ))
        ) : (
          <p className="cmp-muted">{t("recurring.plan.ordersEmpty")}</p>
        )}
      </Card>

      {(running || p.status === "expired" || p.status === "cancelled") && c?.mobile && can ? (
        <Card title={t("recurring.message.title")}>
          <MessageButton
            about={{ planId: p.id }}
            event={running ? "plan_confirmed" : "plan_ended"}
            open={actions.openMessage}
          />
        </Card>
      ) : null}

      <ApprovalCard
        planId={p.id}
        file={page.approval_file}
        canChange={can && !ended}
        actions={actions.file}
      />

      <Card title={t("recurring.plan.calls")}>
        <div className="rec-stack">
          {can && running && !page.items.some((i) => i.kind === "reminder_plan_call") ? (
            <details>
              <summary className="cmp-link">{t("recurring.plan.recordCall")}</summary>
              <div className="rec-stack">
                <p className="cmp-muted">{t("recurring.plan.recordCallHint")}</p>
                <CallPanel
                  itemId={null}
                  planId={p.id}
                  purpose="before_job"
                  timeZone={timeZone}
                  save={actions.call}
                />
              </div>
            </details>
          ) : null}
          <CallLines calls={page.calls} />
        </div>
      </Card>

      <Card title={t("recurring.plan.history")}>
        <ul className="cmp-timeline">
          {page.history.map((h) => (
            <li key={h.id}>
              <span className="cmp-timeline__head">
                <span>{formats.dateTime(h.at)}</span>
                <span>{h.by ?? t("recurring.common.someone")}</span>
              </span>
              <p>
                <HistoryText change={h} />
              </p>
              {h.reason ? <p className="cmp-muted">{h.reason}</p> : null}
            </li>
          ))}
        </ul>
      </Card>

      {ask?.kind === "skip" ? (
        <ReasonAsk
          title={t("recurring.dialog.skipTitle", { date: formats.weekday(ask.original) })}
          text={t("recurring.dialog.skipText")}
          confirmLabel={t("recurring.dialog.skipSave")}
          onClose={() => setAsk(null)}
          onConfirm={(reason) => changeDate(ask.original, null, reason)}
        />
      ) : ask?.kind === "move" ? (
        <ReasonAsk
          title={t("recurring.dialog.moveTitle", { date: formats.weekday(ask.original) })}
          text={t("recurring.dialog.moveText")}
          confirmLabel={t("recurring.dialog.moveSave")}
          date={{ min: page.today }}
          onClose={() => setAsk(null)}
          onConfirm={(reason, day) => changeDate(ask.original, day, reason)}
        />
      ) : ask ? (
        <ReasonAsk
          title={t(`recurring.dialog.${ask.kind === "cancel" ? "stop" : ask.kind}Title`)}
          text={t(`recurring.dialog.${ask.kind === "cancel" ? "stop" : ask.kind}Text`)}
          confirmLabel={t(`recurring.plan.${ask.kind === "cancel" ? "stop" : ask.kind}`)}
          danger={ask.kind === "cancel"}
          onClose={() => setAsk(null)}
          onConfirm={(reason) => setState(ask.kind as "pause" | "resume" | "cancel", reason)}
        />
      ) : null}
    </div>
  );
}

function Coming({
  date: d,
  can,
  ask,
}: {
  date: ComingDate;
  can: boolean;
  ask: (kind: "skip" | "move") => void;
}) {
  const formats = useFormats();
  const original = formats.weekday(d.original_on);
  // The day the person chose, or the planned one; a closed day has already gone to the next open day.
  const target = d.target ?? d.original_on;
  const day = formats.weekday(d.day ?? target);
  const text =
    d.state === "skipped" || d.state === "missed"
      ? t(`recurring.plan.${d.state}`, { original })
      : (d.day ?? target) !== target
        ? t("recurring.plan.movedClosed", { day, original: formats.weekday(target) })
        : d.state === "moved"
          ? t("recurring.plan.movedPerson", { day, original })
          : day;
  const extra = [
    d.missed_why ? t(`recurring.missedWhy.${d.missed_why}`) : null,
    d.reason,
    d.by ? t("recurring.plan.by", { name: d.by }) : null,
  ].filter(Boolean);
  return (
    <div className="rec-line" data-state={d.state}>
      <span className="rec-line__main">
        <span>{text}</span>
        {extra.length ? <span className="cmp-muted">{extra.join(" · ")}</span> : null}
      </span>
      {can ? (
        <span className="rec-line__buttons">
          {d.state === "skipped" ? null : (
            <Button
              variant="ghost"
              aria-label={`${t("recurring.plan.skip")} ${original}`}
              onClick={() => ask("skip")}
            >
              {t("recurring.plan.skip")}
            </Button>
          )}
          <Button
            variant="ghost"
            aria-label={`${t("recurring.plan.move")} ${original}`}
            onClick={() => ask("move")}
          >
            {t("recurring.plan.move")}
          </Button>
        </span>
      ) : null}
    </div>
  );
}

/** What is still open for this recurring order: calls open on their own screen, the rest here. */
function Tasks({ items, finish }: { items: OpenItem[]; finish: PlanActions["finish"] }) {
  const router = useRouter();
  const formats = useFormats();
  const [errors, setErrors] = useState<RecurringErrorKey[]>([]);
  return (
    <Card title={t("recurring.plan.tasks")}>
      {items.map((i) => (
        <div key={i.id} className="rec-line">
          <span className="rec-line__main">
            <span>{t(`recurring.itemKind.${i.kind}`)}</span>
            <span className="cmp-muted">
              {[t("recurring.calls.due", { when: formats.dateTime(i.due_at) }), problemText(i.note)]
                .filter(Boolean)
                .join(" · ")}
            </span>
          </span>
          <span className="rec-line__buttons">
            {i.kind === "recurring_problem" || i.kind === "plan_expiry_reminder" ? (
              <ActionButton
                variant="secondary"
                doneLabel={false}
                onAction={async () => {
                  setErrors([]);
                  const r = await keyedAnswer(finish, "Tasks.finish")(i.id);
                  if (r.ok) router.refresh();
                  else setErrors(r.errors);
                }}
              >
                {t("recurring.plan.taskDone")}
              </ActionButton>
            ) : (
              <Link
                className="cmp-button-link"
                href={
                  i.kind === "declined_recurring_callback"
                    ? `/follow-ups/${i.id}`
                    : `/recurring/calls/${i.id}`
                }
              >
                {t("recurring.common.open")}
              </Link>
            )}
          </span>
        </div>
      ))}
      <RecurringErrors errors={errors} />
    </Card>
  );
}

function HistoryText({ change: h }: { change: PlanChange }) {
  const formats = useFormats();
  if (h.change_kind === "edit") {
    const names = [...new Set(editedFields(h.details).map((k) => t(`recurring.editField.${k}`)))];
    return names.length
      ? t("recurring.history.edit", { fields: names.join(", ") })
      : t("recurring.history.editPlain");
  }
  const why =
    h.change_kind === "date_missed" && typeof h.details.why === "string"
      ? t(`recurring.missedWhy.${h.details.why}`)
      : h.change_kind === "auto_pause" && typeof h.details.kind === "string"
        ? problemText(h.details.kind)
        : h.change_kind === "declined" && typeof h.details.declined_reason === "string"
          ? t(`recurring.declinedReason.${h.details.declined_reason}`)
          : null;
  const text = t(`recurring.history.${h.change_kind}`, {
    date: h.affected_on ? formats.weekday(h.affected_on) : "",
    new: h.new_on ? formats.weekday(h.new_on) : "",
  });
  return why ? `${text}: ${why}` : text;
}
