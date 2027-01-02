"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useMemo, useState } from "react";
import { ActionButton, Button, Dialog, Input, PageHeader, RowToggle, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { useChoice } from "@/core/ui/use-choice";
import { Field } from "@/modules/customers/components/Field";
import {
  LINE_STATUSES,
  lineNote,
  promoterPayout,
  shiftMonth,
  totalsByStatus,
  type LineStatus,
  type PromoterPayLine,
  type PromoterPayPage,
  type ReferralResult,
} from "../model";
import { LineStatusBadge, ReferralErrors, useAction } from "./shared";
import "./referrals.css";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface PromoterPayActions {
  load: (input: { month: string; status: LineStatus | null }) => Promise<PromoterPayPage | null>;
  decide: WithKey<
    (input: {
      ids: string[];
      approve: boolean;
      reason?: string;
    }) => Promise<ReferralResult<{ count: number }>>
  >;
  settle: WithKey<
    (input: {
      ids: string[];
      note?: string;
      total: number;
    }) => Promise<ReferralResult<{ count: number }>>
  >;
}

type Pending = { kind: "reject" } | { kind: "settle" } | null;

/**
 * Promoter pay (Phase 3 section 7): what each promoter is owed for a new customer, month by month.
 * A toggle at the start of a row selects it; people who approve incentives approve or reject, and
 * people who mark incentives settled say the company paid it. HomeDesk never pays anyone.
 */
export function PromoterPayScreen({
  initial,
  currency,
  actions,
}: {
  initial: PromoterPayPage | null;
  currency: string;
  actions: PromoterPayActions;
}) {
  const formats = useFormats();
  const [page, setPage] = useState(initial);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [pending, setPending] = useState<Pending>(null);
  const [text, setText] = useState("");
  const [done, setDone] = useState<number | null>(null);
  const act = useAction(false);

  // The month is the one the shown page answered with; without a page there is none to choose.
  const month = page?.month ?? "";
  const { choice, now, read } = useChoice<{ month: string; status: LineStatus | null }>({
    month,
    status: null,
  });
  const { status } = choice;
  const lines = useMemo(() => page?.lines ?? [], [page]);
  const totals = totalsByStatus(lines);
  const picked = lines.filter((l) => selected.has(l.id));
  const takeBacks = page?.take_backs ?? [];
  const payout = promoterPayout(picked, takeBacks);
  const canApprove = picked.length > 0 && picked.every((l) => l.can_decide);
  const canSettle = picked.length > 0 && picked.every((l) => l.can_settle);

  const reload = async (next: { month: string; status: LineStatus | null }) => {
    setSelected(new Set());
    // Without an answer the old rows stay, under the choice they were read with.
    const got = await read(next, () => actions.load(next));
    if (got) setPage(got);
  };
  const finish = async (r: { count: number } | null) => {
    if (!r) {
      // Not paid, for example because the amount changed meanwhile: the open window shows the new figure.
      if (pending?.kind === "settle") {
        const fresh = await actions.load({ month, status }).catch(() => null);
        if (fresh) {
          setPage(fresh);
          const open = new Set(fresh.lines.filter((l) => l.can_settle).map((l) => l.id));
          setSelected((s) => new Set([...s].filter((id) => open.has(id))));
        }
      }
      return;
    }
    setPending(null);
    setText("");
    setDone(r.count);
    await reload(now());
  };
  const toggle = (l: PromoterPayLine, on: boolean) =>
    setSelected((s) => {
      const n = new Set(s);
      if (on) n.add(l.id);
      else n.delete(l.id);
      return n;
    });

  if (!page) {
    return (
      <div className="app-stack ref-screen">
        <PageHeader title={t("referrals.pay.title")} breadcrumbs={[t("earnings.nav.group")]} />
        <p className="ref-muted">{t("referrals.pay.notAllowed")}</p>
      </div>
    );
  }

  return (
    <div className="app-stack ref-screen">
      <PageHeader
        title={t("referrals.pay.title")}
        meta={<span className="ref-muted">{t("referrals.pay.subtitle")}</span>}
        breadcrumbs={[t("earnings.nav.group")]}
      />
      <div className="ref-pick">
        <Button
          variant="ghost"
          onClick={() => void reload({ month: shiftMonth(now().month, -1), status: now().status })}
        >
          {t("referrals.pay.previous")}
        </Button>
        <span className="ref-row__name ref-figure" aria-live="polite">
          {formats.month(month)}
        </span>
        <Button
          variant="ghost"
          onClick={() => void reload({ month: shiftMonth(now().month, 1), status: now().status })}
        >
          {t("referrals.pay.next")}
        </Button>
        <Field label={t("referrals.pay.status")}>
          <Select
            value={status ?? ""}
            onChange={(e) =>
              void reload({ ...now(), status: (e.target.value || null) as LineStatus | null })
            }
            options={[
              { value: "", label: t("referrals.pay.all") },
              ...LINE_STATUSES.map((s) => ({ value: s, label: t(`referrals.status.${s}`) })),
            ]}
          />
        </Field>
      </div>

      <div className="ref-totals">
        {LINE_STATUSES.map((s) => (
          <div key={s} className="ref-total">
            <span className="ref-muted ref-small">{t(`referrals.status.${s}`)}</span>
            <span className="ref-total__value ref-figure">
              {formats.money(totals[s], currency)}
            </span>
          </div>
        ))}
      </div>

      {takeBacks.length ? (
        <div>
          <p className="ref-muted">{t("referrals.pay.takeBacks")}</p>
          <ul className="ref-list">
            {takeBacks.map((b) => (
              <li key={b.promoter_id} className="ref-row">
                <span className="ref-row__main ref-row__name">{b.promoter}</span>
                <span className="ref-row__amount ref-figure">
                  {formats.money(b.amount, currency)}
                </span>
              </li>
            ))}
          </ul>
        </div>
      ) : null}

      {lines.length ? (
        <ul className="ref-list">
          {lines.map((l) => (
            <li key={l.id} className="ref-row">
              {l.can_decide || l.can_settle ? (
                <RowToggle
                  checked={selected.has(l.id)}
                  onChange={(on: boolean) => toggle(l, on)}
                  rowLabel={t("referrals.pay.select", { name: l.promoter, job: l.job_number })}
                />
              ) : null}
              <div className="ref-row__main">
                <span className="ref-row__name">{l.promoter}</span>
                <span className="ref-muted ref-small">
                  {" · "}
                  {l.is_staff ? t("referrals.promoters.staff") : t("referrals.promoters.outside")}
                  {" · "}
                  <Link href={`/jobs/${l.job_id}`}>{l.job_number}</Link>
                  {" · "}
                  {formats.day(l.earned_on)}
                </span>
                {l.reject_reason ? (
                  <p className="ref-muted ref-small">
                    {t("referrals.pay.rejectedBecause", { reason: l.reject_reason })}
                  </p>
                ) : null}
                {lineNote(l) ? (
                  <p className="ref-muted ref-small">{t(`referrals.note.${lineNote(l)}`)}</p>
                ) : null}
                {l.settle_note ? <p className="ref-muted ref-small">{l.settle_note}</p> : null}
              </div>
              <LineStatusBadge status={l.status} />
              <span className="ref-row__amount ref-figure">
                {formats.money(l.amount, currency)}
              </span>
            </li>
          ))}
        </ul>
      ) : (
        <p className="ref-muted">{t("referrals.pay.empty")}</p>
      )}

      <ReferralErrors errors={act.errors} />
      <div className="ref-actions">
        <ActionButton
          busyLabel={t("core.feel.working")}
          variant="primary"
          disabled={!canApprove || act.busy}
          onAction={() =>
            act
              .run(() =>
                keyedAnswer(
                  actions.decide,
                  "PromoterPayScreen.decide",
                )({ ids: [...selected], approve: true }),
              )
              .then(finish)
          }
          doneLabel={false}
        >
          {t("referrals.pay.approve")}
        </ActionButton>
        <Button
          variant="secondary"
          disabled={!canApprove || act.busy}
          onClick={() => setPending({ kind: "reject" })}
        >
          {t("referrals.pay.reject")}
        </Button>
        <Button
          variant="secondary"
          disabled={!canSettle || act.busy}
          onClick={() => setPending({ kind: "settle" })}
        >
          {t("referrals.pay.settle")}
        </Button>
        <span role="status" aria-live="polite" className="ref-muted ref-small">
          {done !== null ? t("referrals.pay.done", { n: String(done) }) : null}
        </span>
      </div>

      <Dialog
        open={pending !== null}
        title={
          pending?.kind === "reject"
            ? t("referrals.pay.rejectTitle")
            : t("referrals.pay.settleTitle")
        }
        onClose={() => setPending(null)}
        footer={
          <div className="ref-actions">
            <Button variant="ghost" onClick={() => setPending(null)}>
              {t("referrals.common.back")}
            </Button>
            <ActionButton
              busyLabel={t("core.feel.working")}
              variant={pending?.kind === "reject" ? "danger" : "primary"}
              disabled={act.busy || (pending?.kind === "settle" && !canSettle)}
              onAction={() =>
                act
                  .run(() =>
                    pending?.kind === "reject"
                      ? keyedAnswer(
                          actions.decide,
                          "PromoterPayScreen.decide",
                        )({ ids: [...selected], approve: false, reason: text })
                      : keyedAnswer(
                          actions.settle,
                          "PromoterPayScreen.settle",
                        )({ ids: picked.map((l) => l.id), note: text, total: payout.total }),
                  )
                  .then(finish)
              }
              doneLabel={false}
            >
              {pending?.kind === "reject" ? t("referrals.pay.reject") : t("referrals.pay.settle")}
            </ActionButton>
          </div>
        }
      >
        {pending?.kind === "settle" ? (
          <p>
            {payout.taken > 0
              ? t("referrals.pay.toPayLess", {
                  total: formats.money(payout.total, currency),
                  taken: formats.money(payout.taken, currency),
                })
              : t("referrals.pay.toPay", { total: formats.money(payout.total, currency) })}
          </p>
        ) : null}
        <Field
          label={pending?.kind === "reject" ? t("referrals.pay.reason") : t("referrals.pay.note")}
        >
          <Input
            value={text}
            maxLength={pending?.kind === "reject" ? 300 : 200}
            onChange={(e) => setText(e.target.value)}
          />
        </Field>
        <ReferralErrors errors={act.errors} />
      </Dialog>
    </div>
  );
}
