"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { ActionButton, Badge, Button, Icon, Input, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { HeldFields } from "@/core/ui/held-fields";
import { useChoice } from "@/core/ui/use-choice";
import { Field } from "@/modules/customers/components/Field";
import {
  parseAmount,
  secondsLeft,
  type Attempt,
  type DriverHandover,
  type HolderDetail,
  type LeftHandover,
  type MoneyBranch,
  type MoneyResult,
  type ReceiveList,
  type StartedHandover,
} from "../model";
import { AmountField } from "./MoneyFields";
import { MoneyErrors, newKey, useAction } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface ReceiveActions {
  list: (branchId: string) => Promise<ReceiveList | null>;
  detail: (input: {
    branchId: string;
    staffId?: string;
    driverId?: string;
  }) => Promise<HolderDetail | null>;
  start: (input: {
    branchId: string;
    fromStaffId: string;
    countedAmount: string;
    requestKey: string;
  }) => Promise<MoneyResult<StartedHandover>>;
  attempt: (attemptId: string) => Promise<Attempt | null>;
  cancel: (attemptId: string) => Promise<MoneyResult<{ outcome?: string }>>;
  driver: (input: {
    branchId: string;
    driverId: string;
    amount: string;
    requestKey: string;
  }) => Promise<MoneyResult<DriverHandover>>;
  left: (input: {
    branchId: string;
    fromStaffId: string;
    countedAmount: string;
    reason: string;
    requestKey: string;
  }) => Promise<MoneyResult<LeftHandover>>;
}

type Who = { staffId?: string; driverId?: string; name: string; hasLeft?: boolean };

/**
 * Desk: receive cash (Phase 1 section 9.5). Step 1: choose who is handing over and count the cash.
 * Step 2: show the code; the field person types it on their phone and the handover is saved for
 * both at once. External drivers have no app: their cash is recorded without a code and marked
 * "Driver not verified in app". The cash of somebody who left is recorded without a code too, by a
 * Branch Manager or Super Admin, with a reason (DL-6049).
 */
export function ReceiveCashScreen({
  branches,
  initialBranchId,
  initialList,
  currency,
  actions,
}: {
  branches: MoneyBranch[];
  initialBranchId: string;
  initialList: ReceiveList | null;
  currency: string;
  actions: ReceiveActions;
}) {
  const formats = useFormats();
  const { choice: branchId, now, read } = useChoice(initialBranchId);
  const [list, setList] = useState(initialList);
  const [who, setWho] = useState<Who | null>(null);
  const [done, setDone] = useState<string | null>(null);
  const money = (n: number) => formats.money(n, currency);

  /** Another look at the same place. Without an answer the list stays: it is asked again in a moment. */
  const reload = useCallback(async () => {
    const id = now();
    const next = await actions.list(id).catch(() => undefined);
    if (next !== undefined && now() === id) setList(next);
  }, [actions, now]);
  const choose = async (id: string) => {
    const got = await read(id, async () => ({ list: await actions.list(id) }));
    if (got) setList(got.list);
  };

  useEffect(() => {
    if (who) return;
    const poll = setInterval(() => {
      if (document.visibilityState === "visible") void reload();
    }, 15000);
    return () => clearInterval(poll);
  }, [reload, who]);

  const receivable = branches.filter((b) => b.can_receive);

  return (
    <div className="app-stack money-screen">
      <PageHeader title={t("money.receive.title")} breadcrumbs={[t("money.nav.group")]} />
      {receivable.length > 1 && !who ? (
        <Field label={t("money.common.branch")}>
          <Select
            value={branchId}
            onChange={(e) => void choose(e.target.value)}
            options={receivable.map((b) => ({ value: b.id, label: b.name }))}
          />
        </Field>
      ) : null}

      {done ? (
        <p className="money-note money-note--ok" role="status">
          {done}
        </p>
      ) : null}

      {who ? (
        <HandoverFlow
          branchId={branchId}
          who={who}
          money={money}
          actions={actions}
          reRead={() => void reload()}
          onDone={(text) => {
            setDone(text);
            setWho(null);
            void reload();
          }}
          onBack={() => {
            setWho(null);
            void reload();
          }}
        />
      ) : !list ? (
        <p className="money-muted">{t("money.receive.notAllowed")}</p>
      ) : (
        <>
          <section className="money-section">
            <h2 className="money-section__title">{t("money.receive.staffTitle")}</h2>
            {list.staff.length ? (
              <ul className="money-pick">
                {list.staff.map((s) => (
                  <li key={s.staff_id}>
                    <button
                      type="button"
                      className="money-pick__button"
                      disabled={s.has_left && !list.can_receive_left}
                      onClick={() => {
                        setDone(null);
                        setWho({ staffId: s.staff_id, name: s.name, hasLeft: s.has_left });
                      }}
                    >
                      <span className="money-strong">{s.name}</span>
                      <span className="money-amount">{money(s.cash_in_hand)}</span>
                      {s.overdue > 0 ? (
                        <Badge tone="danger" glyph={<Icon name="alert" size={12} />}>
                          {t("money.receive.overdue", { amount: money(s.overdue) })}
                        </Badge>
                      ) : null}
                      {s.has_left ? (
                        <Badge tone="neutral">
                          {t(
                            list.can_receive_left ? "money.receive.left" : "money.receive.leftAsk",
                          )}
                        </Badge>
                      ) : null}
                    </button>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="money-muted">{t("money.receive.noStaff")}</p>
            )}
          </section>
          <section className="money-section">
            <h2 className="money-section__title">{t("money.receive.driversTitle")}</h2>
            {list.drivers.length ? (
              <ul className="money-pick">
                {list.drivers.map((d) => (
                  <li key={d.driver_id}>
                    <button
                      type="button"
                      className="money-pick__button"
                      onClick={() => {
                        setDone(null);
                        setWho({ driverId: d.driver_id, name: d.name });
                      }}
                    >
                      <span className="money-strong">{d.name}</span>
                      <span className="money-amount">{money(d.pending)}</span>
                    </button>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="money-muted">{t("money.receive.noDrivers")}</p>
            )}
          </section>
        </>
      )}
    </div>
  );
}

function HandoverFlow({
  branchId,
  who,
  money,
  actions,
  reRead,
  onDone,
  onBack,
}: {
  branchId: string;
  who: Who;
  money: (n: number) => string;
  actions: ReceiveActions;
  reRead: () => void;
  onDone: (text: string) => void;
  onBack: () => void;
}) {
  const formats = useFormats();
  const [detail, setDetail] = useState<HolderDetail | null>(null);
  const [isLost, setIsLost] = useState(false);
  const [asks, setAsks] = useState(0);
  const [counted, setCounted] = useState("");
  const [reason, setReason] = useState("");
  const [key, setKey] = useState(newKey);
  const [started, setStarted] = useState<StartedHandover | null>(null);
  const [attempt, setAttempt] = useState<Attempt | null>(null);
  const [skew, setSkew] = useState(0);
  const [now, setNow] = useState(() => Date.now());
  const { busy, errors, run, held } = useAction(false, reRead);
  const stop = useAction(false);
  const filledFor = useRef<Who | null>(null);

  useEffect(() => {
    void actions
      .detail({ branchId, staffId: who.staffId, driverId: who.driverId })
      .then((d) => {
        setDetail(d);
        setIsLost(!d);
        // Filled in once: a page that is read again never changes what the person counted.
        if (!d || filledFor.current === who) return;
        filledFor.current = who;
        setCounted(String(d.cash_in_hand));
      })
      .catch(() => setIsLost(true));
  }, [actions, branchId, who, asks]);

  // While the code is showing: follow the attempt every 2 seconds. It stops when the attempt is
  // done, or ten seconds after the code ran out (long enough to hear of a last-second confirmation).
  const attemptId = started?.attempt_id;
  const isOver =
    started !== null &&
    ((attempt !== null && attempt.status !== "waiting") ||
      now + skew > Date.parse(started.expires_at) + 10_000);
  useEffect(() => {
    if (!attemptId || isOver) return;
    const tick = setInterval(() => setNow(Date.now()), 1000);
    const poll = setInterval(() => {
      // Nothing is asked while the tab is hidden (standard 6.1 §13.3 A21, DL-3623).
      if (document.visibilityState !== "visible") return;
      // No answer this time: the next look, two seconds later, asks again.
      const look = actions.attempt(attemptId).catch(() => null);
      void look.then((a) => {
        if (!a) return;
        setAttempt(a);
        setSkew(Date.parse(a.server_time) - Date.now());
        if (a.status === "confirmed")
          onDone(
            t("money.receive.confirmed", {
              amount: money(a.counted_amount),
              from: a.from_name,
              to: a.to_name,
              time: formats.time(a.confirmed_at ?? a.server_time),
            }),
          );
      });
    }, 2000);
    return () => {
      clearInterval(tick);
      clearInterval(poll);
    };
  }, [actions, attemptId, formats, isOver, money, onDone]);

  if (!detail && isLost)
    return (
      <div className="money-section">
        <p className="money-note money-note--bad" role="alert">
          {t("core.errors.noAnswerRead")}
        </p>
        <div className="money-actions">
          <Button variant="ghost" onClick={onBack}>
            {t("money.common.back")}
          </Button>
          <Button
            variant="secondary"
            onClick={() => {
              setIsLost(false);
              setAsks((n) => n + 1);
            }}
          >
            {t("core.feel.retry")}
          </Button>
        </div>
      </div>
    );
  if (!detail) return <p className="money-muted">{t("money.common.loading")}</p>;

  const status = attempt?.status ?? "waiting";
  const left = started ? secondsLeft(started.expires_at, now + skew) : 0;
  const ended = started && (status !== "waiting" || left <= 0);

  if (started && !ended) {
    return (
      <div className="money-code-card">
        <p className="money-code-card__lead">{t("money.receive.showCode", { name: who.name })}</p>
        <p className="money-code" aria-label={t("money.receive.codeLabel")}>
          {started.code.slice(0, 3)} {started.code.slice(3)}
        </p>
        <p className="money-muted">
          {t("money.receive.waitingFor", {
            name: who.name,
            amount: money(started.counted_amount),
            seconds: left,
          })}
        </p>
        {attempt && attempt.wrong_tries > 0 ? (
          <p className="money-note money-note--bad">
            {t("money.receive.wrongTries", { count: attempt.wrong_tries })}
          </p>
        ) : null}
        <ActionButton
          actsAtOnce
          busy={stop.busy}
          doneLabel={false}
          variant="ghost"
          onAction={() =>
            stop
              .run(() => actions.cancel(started.attempt_id))
              .then((r) => {
                // No answer, or it was confirmed in the same moment: the code stays on screen, and the
                // look at it every two seconds says how it ended.
                if (r?.outcome !== "cancelled") return;
                setStarted(null);
                setAttempt(null);
                setKey(newKey());
              })
          }
        >
          {t("money.receive.cancel")}
        </ActionButton>
      </div>
    );
  }

  return (
    <div className="money-section">
      <div className="money-section__head">
        <h2 className="money-section__title">{who.name}</h2>
        <Button variant="ghost" size="sm" onClick={onBack}>
          {t("money.common.back")}
        </Button>
      </div>
      {ended ? (
        <p className="money-note money-note--bad" role="status">
          {t(`money.receive.ended.${status === "waiting" ? "expired" : status}`)}
        </p>
      ) : null}
      <p className="money-big">
        {t("money.receive.expected", { amount: money(detail.cash_in_hand) })}
      </p>
      {detail.held.length ? (
        <ul className="money-list">
          {detail.held.map((h) => (
            <li key={h.payment_id} className="money-item">
              <div className="money-item__main">
                <span className="money-mono">{h.job_number}</span>
                <span className="money-muted">{formats.dateTime(h.collected_at)}</span>
                <span className="money-amount">{money(h.amount)}</span>
              </div>
            </li>
          ))}
        </ul>
      ) : null}
      {who.driverId ? (
        <p className="money-note money-note--bad">{t("money.receive.driverNoCode")}</p>
      ) : null}
      {who.hasLeft ? (
        <p className="money-note money-note--bad">
          {t("money.receive.leftNoCode", { name: who.name })}
        </p>
      ) : null}
      <form
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          if (!parseAmount(counted)) return;
          if (who.driverId) {
            void run(() =>
              actions.driver({
                branchId,
                driverId: who.driverId!,
                amount: counted,
                requestKey: key,
              }),
            ).then(
              (r) =>
                r !== null &&
                onDone(
                  r.received_at && r.to_name
                    ? t("money.receive.driverDoneFull", {
                        amount: money(Number(counted)),
                        from: who.name,
                        to: r.to_name,
                        time: formats.time(r.received_at),
                      })
                    : t("money.receive.driverDone", {
                        name: who.name,
                        amount: money(Number(counted)),
                      }),
                ),
            );
            return;
          }
          if (who.hasLeft) {
            void run(() =>
              actions.left({
                branchId,
                fromStaffId: who.staffId!,
                countedAmount: counted,
                reason,
                requestKey: key,
              }),
            ).then((r) => {
              if (r === null) return;
              onDone(
                t(r.left_in_hand ? "money.receive.leftDonePart" : "money.receive.leftDone", {
                  amount: money(Number(counted)),
                  name: who.name,
                  left: money(r.left_in_hand ?? 0),
                }),
              );
            });
            return;
          }
          void run(() =>
            actions.start({
              branchId,
              fromStaffId: who.staffId!,
              countedAmount: counted,
              requestKey: key,
            }),
          ).then((s) => {
            setKey(newKey());
            if (s) {
              setAttempt(null);
              setStarted(s);
            }
          });
        }}
      >
        <HeldFields held={held}>
          <AmountField label={t("money.receive.counted")} value={counted} onChange={setCounted} />
          {who.hasLeft ? (
            <Field label={t("money.common.reason")} required>
              <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
            </Field>
          ) : null}
        </HeldFields>
        {parseAmount(counted) && Number(counted) < detail.cash_in_hand ? (
          <p className="money-muted">
            {t(who.hasLeft ? "money.receive.leftPartHint" : "money.receive.partialHint", {
              left: money(detail.cash_in_hand - Number(counted)),
            })}
          </p>
        ) : null}
        <MoneyErrors errors={errors} />
        <ActionButton
          busy={busy}
          doneLabel={false}
          type="submit"
          variant="primary"
          size="lg"
          fullWidth
          disabled={!parseAmount(counted) || (who.hasLeft && !reason.trim())}
        >
          {who.driverId || who.hasLeft
            ? t("money.receive.recordDriver")
            : started
              ? t("money.receive.startAgain")
              : t("money.receive.getCode")}
        </ActionButton>
      </form>
    </div>
  );
}
