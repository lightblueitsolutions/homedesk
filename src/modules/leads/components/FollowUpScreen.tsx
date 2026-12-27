"use client";
import { readOrSay } from "@/core/ui/no-connection";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useRef, useState } from "react";
import { ActionButton, Badge, PageHeader, toast, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { formatDialNumber, telHref } from "@/modules/jobs/model";
import {
  MAX_UNANSWERED,
  WIN_BACK_GONE,
  WIN_BACK_OUTCOMES,
  type FollowUpItem,
  type FollowUpList,
  type FollowUpRow,
  type LeadsResult,
} from "../model";
import { problemText } from "@/modules/recurring/model";
import { CallHistory } from "./LeadCallScreen";
import { DialNumber } from "./DialNumber";
import { OutcomePanel, type OutcomeInput } from "./OutcomePanel";

/** The kind of a Follow-up list row in plain words (step 4 adds its own kinds to the language file). */
const kindLabel = (kind: string) => t(`leads.followUps.kinds.${kind}`);

/**
 * The Follow-up list (section 4.1: RC, BM, OW and lead owners): everything due a call today in one
 * list, overdue first: lead calls, deferred first entries whose call-back day has come, recurring
 * confirm calls, reminder-plan calls, declined-recurring call-backs and win-back calls. "Only mine"
 * narrows it to the person's own leads and calls.
 */
export function FollowUpScreen({
  initial,
  countryCode,
  winBack = 0,
  refresh,
}: {
  initial: FollowUpList;
  /** Lapsed customers nobody has called yet: they stand on their own list (DL-6305). */
  winBack?: number;
  countryCode: string;
  refresh: (mine: boolean) => Promise<FollowUpList | null>;
}) {
  const [list, setList] = useState(initial);
  const [mine, setMine] = useState(false);
  const [busy, setBusy] = useState(false);
  const asked = useRef(0);

  // The old list stays, dimmed, until the new one arrives (standard 8.1 section 25.6).
  const reload = async (m: boolean) => {
    const ticket = ++asked.current;
    setBusy(true);
    const next = await readOrSay(refresh(m));
    if (ticket !== asked.current) return;
    setBusy(false);
    if (next) setList(next);
  };

  const overdue = list.rows.filter((r) => r.is_overdue).length;

  return (
    <div className="leads">
      <PageHeader
        title={t("leads.followUps.title")}
        meta={
          <span className="leads-muted">
            {t("leads.followUps.summary", { n: list.rows.length, overdue })}
          </span>
        }
        actions={
          <ActionButton
            variant="secondary"
            onAction={() => reload(mine)}
            busyLabel={t("leads.common.loading")}
            doneLabel={false}
          >
            {t("leads.common.refresh")}
          </ActionButton>
        }
      />
      <div className="leads-filters">
        <Toggle
          label={t("leads.followUps.onlyMine")}
          checked={mine}
          onChange={(m) => {
            setMine(m);
            void reload(m);
          }}
        />
      </div>
      {winBack > 0 ? (
        <p className="leads-note">
          {t("leads.followUps.winBack", { n: winBack })}{" "}
          <Link className="leads-button-link hd-focusable" href="/follow-ups/win-back?state=new">
            {t("leads.winBack.title")}
          </Link>
        </p>
      ) : null}
      {list.rows.length === 0 ? (
        <p className="leads-empty">{t("leads.followUps.empty")}</p>
      ) : (
        <ul
          className="leads-cards hd-live"
          data-refreshing={busy ? "true" : undefined}
          aria-busy={busy || undefined}
        >
          {list.rows.map((r) => (
            <FollowUpCard key={`${r.kind}-${r.id}`} row={r} countryCode={countryCode} />
          ))}
        </ul>
      )}
    </div>
  );
}

function FollowUpCard({ row, countryCode }: { row: FollowUpRow; countryCode: string }) {
  const formats = useFormats();
  const when = /^\d{4}-\d{2}-\d{2}$/.test(row.due_at)
    ? formats.date(row.due_at)
    : formats.dateTime(row.due_at);
  const open =
    row.kind === "lead"
      ? t("leads.followUps.openLead")
      : row.kind === "deferred_entry"
        ? t("leads.followUps.openJob")
        : t("leads.followUps.openItem");
  return (
    <li className="leads-card" data-overdue={row.is_overdue ? "true" : undefined}>
      <div className="leads-card__main leads-card__main--static">
        <span className="leads-card__top">
          <span className="leads-card__name">{row.name ?? t("leads.list.noName")}</span>
          <Badge
            tone={row.kind === "lead" ? "info" : row.kind === "deferred_entry" ? "warn" : "neutral"}
          >
            {kindLabel(row.kind)}
          </Badge>
        </span>
        {row.mobile ? (
          <a className="leads-card__mobile hd-focusable" href={telHref(row.mobile, countryCode)}>
            {formatDialNumber(row.mobile)}
          </a>
        ) : null}
        <span className="leads-card__meta">
          <span className={row.is_overdue ? "leads-overdue" : undefined}>
            {row.is_overdue
              ? t("leads.followUps.overdueSince", { when })
              : t("leads.followUps.dueAt", { when })}
          </span>
          {row.workspace_name ? <span>{row.workspace_name}</span> : null}
          {row.job_number ? <span>{row.job_number}</span> : null}
          {row.kind === "deferred_entry" && row.reason ? (
            <span>{t(`leads.followUps.deferReasons.${row.reason}`)}</span>
          ) : null}
          {row.kind === "lead" && row.attempts ? (
            <span>{t("leads.list.attempts", { n: row.attempts, max: MAX_UNANSWERED })}</span>
          ) : null}
          {row.owner_name ? <span>{t("leads.list.owner", { name: row.owner_name })}</span> : null}
        </span>
        {row.note ? (
          <span className="leads-muted">
            {row.kind === "recurring_problem" ? problemText(row.note) : row.note}
          </span>
        ) : null}
      </div>
      {row.href ? (
        <Link className="leads-card__go hd-focusable" href={row.href}>
          {open}
        </Link>
      ) : null}
    </li>
  );
}

/**
 * A follow-up item's call screen (win-back, declined-recurring call-back, reminder-plan and next-step
 * calls): the number to dial, what happened with the lead outcomes, and earlier calls. "Interested —
 * convert now" opens First entry for the customer.
 */
export function ItemCallScreen({
  item,
  timeZone,
  countryCode,
  save,
}: {
  item: FollowUpItem;
  timeZone: string;
  countryCode: string;
  save: WithKey<(input: OutcomeInput & { itemId: string }) => Promise<LeadsResult<unknown>>>;
}) {
  const formats = useFormats();
  const router = useRouter();
  const facts = item.win_back;
  const mayNotCall = item.gone === "no_contact" || item.gone === "customer_gone";
  return (
    <div className="leads leads--call">
      <PageHeader
        title={item.name ?? t("leads.list.noName")}
        breadcrumbs={[t("leads.followUps.title")]}
        meta={<Badge tone="neutral">{kindLabel(item.kind)}</Badge>}
      />
      <section className="leads-callhead" aria-label={t("leads.call.contact")}>
        {item.gone ? (
          <p className="leads-note" role="alert">
            {t(`leads.winBack.gone.${item.gone}`)}
          </p>
        ) : null}
        {item.mobile && !mayNotCall ? (
          <DialNumber mobile={item.mobile} countryCode={countryCode} />
        ) : null}
        <dl className="leads-facts">
          <dt>{t("leads.followUps.due")}</dt>
          <dd>{formats.dateTime(item.due_at)}</dd>
          {item.workspace_name ? (
            <>
              <dt>{t(facts ? "leads.winBack.workspace" : "leads.fields.workspace")}</dt>
              <dd>{item.workspace_name}</dd>
            </>
          ) : null}
          {facts ? (
            <>
              <dt>{t("leads.winBack.lastOrderShort")}</dt>
              <dd>
                {facts.last_order_id ? (
                  <Link className="leads-link" href={`/jobs/${facts.last_order_id}`}>
                    {facts.last_order}
                  </Link>
                ) : (
                  facts.last_order
                )}{" "}
                {t("leads.winBack.lastOrderFact", {
                  date: formats.day(facts.last_on),
                  days: formats.count(facts.days),
                })}
              </dd>
              <dt>{t("leads.winBack.ordersFact")}</dt>
              <dd>{formats.count(facts.orders)}</dd>
              {facts.spent !== null ? (
                <>
                  <dt>{t("leads.winBack.spentFact")}</dt>
                  <dd>{formats.money(facts.spent)}</dd>
                </>
              ) : null}
              <dt>{t("leads.winBack.caller")}</dt>
              <dd>{facts.caller ?? t("leads.winBack.callerNone")}</dd>
            </>
          ) : null}
          {item.note ? (
            <>
              <dt>{t("leads.fields.notes")}</dt>
              <dd>{item.note}</dd>
            </>
          ) : null}
          {item.status !== "open" ? (
            <>
              <dt>{t("leads.followUps.result")}</dt>
              <dd>
                {item.outcome
                  ? t(
                      (WIN_BACK_GONE as readonly string[]).includes(item.outcome)
                        ? `leads.winBack.gone.${item.outcome}`
                        : `leads.outcomes.${item.outcome}`,
                    )
                  : t(`leads.followUps.status.${item.status}`)}
              </dd>
            </>
          ) : null}
        </dl>
        <Link className="leads-link" href={`/customers/${item.customer_id}`}>
          {t("leads.followUps.openCustomer")}
        </Link>
        {facts ? (
          <Link className="leads-link" href="/follow-ups/win-back">
            {t("leads.winBack.back")}
          </Link>
        ) : null}
      </section>
      {item.can_call ? (
        <OutcomePanel
          convertHref={`/follow-ups/${item.id}/convert`}
          timeZone={timeZone}
          outcomes={facts ? WIN_BACK_OUTCOMES : undefined}
          save={(input) => keyedAnswer(save, "ItemCallScreen.save")({ ...input, itemId: item.id })}
          onSaved={(o) => {
            toast.success(t("leads.call.saved", { outcome: t(`leads.outcomes.${o}`) }));
            router.refresh();
          }}
        />
      ) : null}
      <CallHistory calls={item.calls} />
    </div>
  );
}
