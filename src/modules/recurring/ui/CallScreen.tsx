"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Badge, Card, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { useFormats } from "@/core/regional/RegionalProvider";
import { formatDialNumber, telHref } from "@/modules/jobs/model";
import {
  MAX_UNANSWERED,
  problemText,
  repeatText,
  type CallPage,
  type RecurringErrorKey,
  type RecurringResult,
} from "../model";
import { CallLines, CallPanel, type SaveCall } from "./CallPanel";
import { MessageButton, type OpenMessage } from "./MessageButton";
import { RecurringErrors, StatusBadge } from "./parts";

/**
 * One call or task about a recurring order: who to call, what was agreed, and what came of it.
 * Whoever works the follow-up list may use it, also without the right to change recurring orders.
 */
export function CallScreen({
  call,
  countryCode,
  timeZone,
  canMakeOrder,
  save,
  finish,
  openMessage,
}: {
  call: CallPage;
  countryCode: string;
  timeZone: string;
  canMakeOrder: boolean;
  save: SaveCall;
  finish: WithKey<(itemId: string) => Promise<RecurringResult<unknown>>>;
  openMessage: OpenMessage;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [errors, setErrors] = useState<RecurringErrorKey[]>([]);
  const p = call.plan;
  const c = call.customer;
  const isCall = call.kind === "recurring_confirm" || call.kind === "reminder_plan_call";
  const open = call.status === "open";
  return (
    <div className="cmp">
      <PageHeader
        title={c?.name ?? t("recurring.common.noName")}
        breadcrumbs={[t("recurring.list.title"), t("recurring.tabs.calls")]}
        meta={
          <>
            <Badge tone="neutral" dot={false}>
              {t(`recurring.itemKind.${call.kind}`)}
            </Badge>
            <StatusBadge status={p.status} />
          </>
        }
      />
      <Card>
        <div className="rec-stack">
          {c?.mobile ? (
            <a className="rec-phone rec-dial" href={telHref(c.mobile, countryCode)}>
              {formatDialNumber(c.mobile)}
            </a>
          ) : null}
          <dl className="cmp-facts">
            <Fact label={t("recurring.fields.needs")}>{p.needs_text}</Fact>
            <Fact label={t("recurring.fields.repeats")}>{repeatText(p)}</Fact>
            <Fact label={t("recurring.fields.firstOn")}>{formats.weekday(p.first_on)}</Fact>
            <Fact label={t("recurring.fields.endsOn")}>{formats.weekday(p.ends_on)}</Fact>
            {call.for_on ? (
              <Fact label={t("recurring.fields.forOn")}>{formats.weekday(call.for_on)}</Fact>
            ) : p.next_on ? (
              <Fact label={t("recurring.fields.nextOn")}>{formats.weekday(p.next_on)}</Fact>
            ) : null}
            {call.person_name ? (
              <Fact label={t("recurring.fields.person")}>{call.person_name}</Fact>
            ) : null}
            {call.address_text ? (
              <Fact label={t("recurring.fields.address")}>{call.address_text}</Fact>
            ) : null}
            {p.expected_amount !== null ? (
              <Fact label={t("recurring.fields.amount")}>{formats.money(p.expected_amount)}</Fact>
            ) : null}
            <Fact label={t("recurring.fields.workspace")}>
              {[call.workspace_name, call.branch_name].filter(Boolean).join(" · ")}
            </Fact>
            {call.signed_by ? (
              <Fact label={t("recurring.fields.signedBy")}>{call.signed_by}</Fact>
            ) : null}
            <Fact label={t("recurring.call.due")}>{formats.dateTime(call.due_at)}</Fact>
            {call.note ? (
              <Fact label={t("recurring.call.note")}>{problemText(call.note)}</Fact>
            ) : null}
            {open ? null : (
              <Fact label={t("recurring.call.result")}>
                {call.outcome && call.outcome in OUTCOME_KEYS
                  ? t(`recurring.outcome.${call.outcome}`)
                  : t(`recurring.call.${call.status}`)}
              </Fact>
            )}
          </dl>
          {isCall &&
          open &&
          p.status !== "expired" &&
          p.unreachable_in_row > 0 &&
          p.unreachable_in_row < MAX_UNANSWERED ? (
            <p className="cmp-notice">
              {t("recurring.plan.unanswered", { n: p.unreachable_in_row })}
            </p>
          ) : null}
          <div className="cmp-actions cmp-actions--start">
            {call.can_open_plan ? (
              <Link className="cmp-button-link" href={`/recurring/${p.id}`}>
                {t("recurring.call.openPlan")}
              </Link>
            ) : null}
            {c ? (
              <Link className="cmp-button-link" href={`/customers/${c.id}`}>
                {t("recurring.call.openCustomer")}
              </Link>
            ) : null}
          </div>
        </div>
      </Card>
      {open && isCall ? (
        <Card>
          <CallPanel
            itemId={call.id}
            planId={null}
            purpose={call.kind === "recurring_confirm" ? "confirm" : "reminder"}
            makeOrderHref={
              call.kind === "reminder_plan_call" && canMakeOrder
                ? `/follow-ups/${call.id}/convert`
                : undefined
            }
            timeZone={timeZone}
            save={save}
          />
        </Card>
      ) : null}
      {call.kind === "recurring_confirm" && !open && p.status === "active" ? (
        <Card title={t("recurring.message.title")}>
          <MessageButton about={{ itemId: call.id }} event="plan_confirmed" open={openMessage} />
        </Card>
      ) : null}
      {open && !isCall ? (
        <Card>
          <div className="rec-stack">
            <p className="cmp-text">{t(`recurring.call.itemHint.${call.kind}`)}</p>
            {call.kind === "plan_expired_message" ? (
              <MessageButton about={{ itemId: call.id }} event="plan_ended" open={openMessage} />
            ) : null}
            <RecurringErrors errors={errors} />
            {call.kind === "declined_recurring_callback" ? (
              <div className="cmp-actions cmp-actions--start">
                <Link className="cmp-button-link" href={`/follow-ups/${call.id}`}>
                  {t("recurring.list.openCall")}
                </Link>
              </div>
            ) : (
              <div className="cmp-actions cmp-actions--start">
                <ActionButton
                  variant="secondary"
                  doneLabel={false}
                  onAction={async () => {
                    setErrors([]);
                    const r = await keyedAnswer(finish, "CallScreen.finish")(call.id);
                    if (r.ok) router.refresh();
                    else setErrors(r.errors);
                  }}
                >
                  {t("recurring.call.itemDone")}
                </ActionButton>
              </div>
            )}
          </div>
        </Card>
      ) : null}
      <Card title={t("recurring.plan.calls")}>
        <CallLines calls={call.calls} />
      </Card>
    </div>
  );
}

const OUTCOME_KEYS = {
  confirmed: 1,
  declined: 1,
  call_later: 1,
  no_answer: 1,
  not_reachable: 1,
};

export function Fact({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{children}</dd>
    </div>
  );
}
