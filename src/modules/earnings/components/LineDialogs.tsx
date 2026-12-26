"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useEffect, useState, type ReactNode } from "react";
import { ActionButton, Button, Dialog, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import {
  DISPUTE_DECISIONS,
  parseNumber,
  type DisputeDecision,
  type EarningsResult,
  type Line,
  type SettlePreview,
} from "../model";
import { EarningsErrors, useAction } from "./shared";

// The small windows of the incentive lists: dispute a line, decide a dispute, correct a paid line,
// and mark lines settled. Each is mounted only while it is open, so it always starts empty.

function Frame({
  title,
  hint,
  onClose,
  save,
  children,
}: {
  title: string;
  hint: string;
  onClose: () => void;
  save: ReactNode;
  children: ReactNode;
}) {
  return (
    <Dialog
      open
      title={title}
      description={hint}
      onClose={onClose}
      footer={
        <div className="earn-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("earnings.common.cancel")}
          </Button>
          {save}
        </div>
      }
    >
      {children}
    </Dialog>
  );
}

/** Which order and amount a window is about. */
function About({ line, currency }: { line: Line; currency: string }) {
  const formats = useFormats();
  return (
    <p className="earn-strong">
      {[
        line.staff_name,
        t("earnings.lines.job", { number: line.job_number }),
        formats.money(line.amount, currency),
      ]
        .filter(Boolean)
        .join(" · ")}
    </p>
  );
}

export type DisputeAction = WithKey<
  (input: { lineId: string; reason: string }) => Promise<EarningsResult<{ dispute_id: string }>>
>;
export function DisputeDialog({
  line,
  currency,
  dispute,
  onClose,
  onDone,
}: {
  line: Line;
  currency: string;
  dispute: DisputeAction;
  onClose: () => void;
  onDone: () => Promise<void>;
}) {
  const [reason, setReason] = useState("");
  const { busy, errors, run } = useAction(false);
  return (
    <Frame
      title={t("earnings.mine.disputeTitle")}
      hint={t("earnings.mine.disputeHint")}
      onClose={onClose}
      save={
        <ActionButton
          busyLabel={t("core.feel.working")}
          variant="primary"
          disabled={busy || !reason.trim()}
          doneLabel={false}
          onAction={async () => {
            if (
              await run(() =>
                keyedAnswer(dispute, "DisputeDialog.dispute")({ lineId: line.id, reason }),
              )
            )
              await onDone();
          }}
        >
          {t("earnings.mine.sendDispute")}
        </ActionButton>
      }
    >
      <About line={line} currency={currency} />
      <Field label={t("earnings.mine.disputeWhy")} required>
        <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
      </Field>
      <EarningsErrors errors={errors} />
    </Frame>
  );
}

export type DecideAction = WithKey<
  (input: {
    disputeId: string;
    decision: DisputeDecision;
    note: string;
    newAmount: string;
  }) => Promise<EarningsResult<{ dispute_id: string }>>
>;
export function DecideDialog({
  line,
  currency,
  decide,
  mayPayRaised,
  onClose,
  onDone,
}: {
  line: Line;
  currency: string;
  decide: DecideAction;
  mayPayRaised: boolean;
  onClose: () => void;
  onDone: () => Promise<void>;
}) {
  const [decision, setDecision] = useState<DisputeDecision>("keep");
  const [amount, setAmount] = useState("");
  const [note, setNote] = useState("");
  const { busy, errors, run } = useAction(false);
  // A line that takes back is typed without its minus, and stays one.
  const minus = line.amount < 0;
  const typed = parseNumber(amount);
  const signed = typed === null ? null : Number(typed) * (minus ? -1 : 1);
  // Letting go of an amount to take back raises what the person gets, as a higher amount does.
  const raises =
    (decision === "change" && signed !== null && signed > line.amount) ||
    (decision === "reject" && minus);
  return (
    <Frame
      title={t("earnings.lines.decideTitle")}
      hint={t("earnings.lines.decideHint")}
      onClose={onClose}
      save={
        <ActionButton
          busyLabel={t("core.feel.working")}
          variant={decision === "reject" ? "danger" : "primary"}
          disabled={busy || !note.trim() || (decision === "change" && !signed)}
          doneLabel={false}
          onAction={async () => {
            const done = await run(() =>
              keyedAnswer(
                decide,
                "DecideDialog.decide",
              )({
                disputeId: line.dispute!.id,
                decision,
                note,
                newAmount: typed === null ? "" : `${minus ? "-" : ""}${typed}`,
              }),
            );
            if (done) await onDone();
          }}
        >
          {t("earnings.lines.saveDecision")}
        </ActionButton>
      }
    >
      <About line={line} currency={currency} />
      <p>{t("earnings.dispute.open", { reason: line.dispute?.reason ?? "" })}</p>
      <Field label={t("earnings.lines.decision")}>
        <Select
          value={decision}
          onChange={(e) => setDecision(e.target.value as DisputeDecision)}
          options={DISPUTE_DECISIONS.map((d) => ({
            value: d,
            label: t(`earnings.dispute.decisions.${d}`),
          }))}
        />
      </Field>
      {decision === "change" ? (
        <Field
          label={minus ? t("earnings.lines.newTakeBack") : t("earnings.lines.newAmount")}
          required
        >
          <Input inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} />
        </Field>
      ) : null}
      {raises && !mayPayRaised ? (
        <p className="earn-muted">{t("earnings.lines.raisesHint")}</p>
      ) : null}
      <Field label={t("earnings.lines.decisionNote")} required>
        <Input value={note} maxLength={300} onChange={(e) => setNote(e.target.value)} />
      </Field>
      <EarningsErrors errors={errors} />
    </Frame>
  );
}

export type CorrectAction = WithKey<
  (input: {
    lineId: string;
    amount: string;
    reason: string;
  }) => Promise<EarningsResult<{ line_id: string }>>
>;
export function CorrectDialog({
  line,
  currency,
  correct,
  mayPayRaised,
  onClose,
  onDone,
}: {
  line: Line;
  currency: string;
  correct: CorrectAction;
  mayPayRaised: boolean;
  onClose: () => void;
  onDone: () => Promise<void>;
}) {
  const [way, setWay] = useState<"take" | "give">("take");
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const { busy, errors, run } = useAction(false);
  const typed = parseNumber(amount);
  return (
    <Frame
      title={t("earnings.lines.correctTitle")}
      hint={t("earnings.lines.correctHint")}
      onClose={onClose}
      save={
        <ActionButton
          busyLabel={t("core.feel.working")}
          variant="primary"
          disabled={busy || !Number(typed) || !reason.trim()}
          doneLabel={false}
          onAction={async () => {
            const done = await run(() =>
              keyedAnswer(
                correct,
                "CorrectDialog.correct",
              )({
                lineId: line.id,
                amount: `${way === "take" ? "-" : ""}${typed}`,
                reason,
              }),
            );
            if (done) await onDone();
          }}
        >
          {t("earnings.lines.saveCorrection")}
        </ActionButton>
      }
    >
      <About line={line} currency={currency} />
      <Field label={t("earnings.lines.direction")}>
        <Select
          value={way}
          onChange={(e) => setWay(e.target.value as "take" | "give")}
          options={[
            { value: "take", label: t("earnings.lines.takeBack") },
            { value: "give", label: t("earnings.lines.giveMore") },
          ]}
        />
      </Field>
      <Field
        label={t("earnings.lines.correctAmount")}
        hint={way === "give" && !mayPayRaised ? t("earnings.lines.raisesHint") : undefined}
        required
      >
        <Input inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} />
      </Field>
      <Field label={t("earnings.common.reason")} required>
        <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
      </Field>
      <EarningsErrors errors={errors} />
    </Frame>
  );
}

export type SettleAction = WithKey<
  (input: {
    lineIds: string[];
    note: string;
    total: number;
  }) => Promise<EarningsResult<{ count: number }>>
>;
/** Mark lines settled: first what it comes to, per person, with everything taken off or left out. */
export function SettleDialog({
  lines,
  currency,
  preview,
  settle,
  onClose,
  onDone,
}: {
  lines: Line[];
  currency: string;
  preview: (lineIds: string[]) => Promise<SettlePreview | null>;
  settle: SettleAction;
  onClose: () => void;
  onDone: (count: number) => Promise<void>;
}) {
  const formats = useFormats();
  const [note, setNote] = useState("");
  const [round, setRound] = useState(0);
  const [plan, setPlan] = useState<SettlePreview | null | undefined>(undefined);
  const { busy, errors, run } = useAction(false);
  const ids = lines.map((l) => l.id);
  const key = ids.join();
  useEffect(() => {
    let live = true;
    void preview(key.split(","))
      .catch(() => null)
      .then((p) => {
        if (live) setPlan(p);
      });
    return () => {
      live = false;
    };
  }, [key, preview, round]);
  const money = (n: number) => formats.money(n, currency);
  const used = plan?.people.some((p) => p.lines.some((l) => Number(l.used) !== 0));
  return (
    <Frame
      title={t("earnings.lines.settleTitle")}
      hint={t("earnings.lines.settleHint")}
      onClose={onClose}
      save={
        <ActionButton
          busyLabel={t("core.feel.working")}
          variant="primary"
          disabled={busy || !plan || !used}
          doneLabel={false}
          onAction={async () => {
            const r = await run(() =>
              keyedAnswer(
                settle,
                "SettleDialog.settle",
              )({ lineIds: ids, note, total: Number(plan!.total) }),
            );
            if (r) await onDone(r.count);
            else setRound((n) => n + 1);
          }}
        >
          {t("earnings.lines.settle")}
        </ActionButton>
      }
    >
      {plan === undefined ? (
        <p className="earn-muted">{t("earnings.lines.settleLoading")}</p>
      ) : plan === null ? (
        <p className="earn-errors">{t("earnings.lines.settleFailed")}</p>
      ) : (
        <>
          <p className="earn-strong">
            {t("earnings.lines.settleTotal", { amount: money(plan.total) })}
          </p>
          <ul className="earn-list">
            {plan.people.map((p) => {
              const out = p.lines.filter((l) => l.what === "disputed" || l.what === "by_you");
              const minus = p.lines.filter((l) => Number(l.used) < 0);
              const later = p.lines.filter((l) => l.what === "not_approved");
              return (
                <li key={p.staff_id} className="earn-pay">
                  <div className="earn-item__main">
                    <span className="earn-strong">{p.name}</span>
                    <span className="earn-amount">{money(p.pays)}</span>
                  </div>
                  {minus.length ? (
                    <p className="earn-muted">
                      {`${t("earnings.lines.added")} ${money(p.added)} · ${t("earnings.lines.takenOff")} ${money(p.taken_off)}`}
                    </p>
                  ) : null}
                  {minus.map((l) => (
                    <p key={l.line_id} className="earn-muted">
                      {[t("earnings.lines.job", { number: l.job_number }), money(l.used), l.reason]
                        .filter(Boolean)
                        .join(" · ")}
                    </p>
                  ))}
                  {Number(p.waits) < 0 ? (
                    <p>{`${t("earnings.lines.waits")}: ${money(p.waits)}`}</p>
                  ) : null}
                  {later.map((l) => (
                    <p key={l.line_id}>
                      {`${t("earnings.lines.notApproved")}: ${[
                        t("earnings.lines.job", { number: l.job_number }),
                        money(l.amount),
                        l.reason,
                      ]
                        .filter(Boolean)
                        .join(" · ")}`}
                    </p>
                  ))}
                  {out.length ? (
                    <p>
                      {`${t("earnings.lines.leftOut")}: `}
                      {out
                        .map(
                          (l) =>
                            `${t("earnings.lines.job", { number: l.job_number })} (${
                              l.what === "disputed"
                                ? t("earnings.lines.disputed")
                                : t("earnings.lines.raisedByYou")
                            })`,
                        )
                        .join(", ")}
                    </p>
                  ) : null}
                </li>
              );
            })}
          </ul>
        </>
      )}
      <Field label={t("earnings.common.noteOptional")}>
        <Input value={note} maxLength={200} onChange={(e) => setNote(e.target.value)} />
      </Field>
      <EarningsErrors errors={errors} />
    </Frame>
  );
}
