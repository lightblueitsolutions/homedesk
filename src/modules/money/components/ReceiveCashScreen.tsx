"use client";

import { useCallback, useEffect, useState } from "react";
import { ActionButton, Badge, Button, Icon, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  parseAmount,
  secondsLeft,
  type Attempt,
  type DriverHandover,
  type HolderDetail,
  type MoneyBranch,
  type MoneyResult,
  type ReceiveList,
  type StartedHandover,
} from "../model";
import { AmountField } from "./PaymentPanel";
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
  cancel: (attemptId: string) => Promise<MoneyResult<unknown>>;
  driver: (input: {
    branchId: string;
    driverId: string;
    amount: string;
    requestKey: string;
  }) => Promise<MoneyResult<DriverHandover>>;
}

type Who = { staffId?: string; driverId?: string; name: string };

/**
 * Desk: receive cash (Phase 1 section 9.5). Step 1: choose who is handing over and count the cash.
 * Step 2: show the code; the field person types it on their phone and the handover is saved for
 * both at once. External drivers have no app: their cash is recorded without a code and marked
 * "Driver not verified in app".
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
  const [branchId, setBranchId] = useState(initialBranchId);
  const [list, setList] = useState(initialList);
  const [who, setWho] = useState<Who | null>(null);
  const [done, setDone] = useState<string | null>(null);
  const money = (n: number) => formats.money(n, currency);

  const reload = useCallback(
    async (id = branchId) => {
      setList(await actions.list(id).catch(() => null));
    },
    [actions, branchId],
  );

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
            onChange={(e) => {
              setBranchId(e.target.value);
              void reload(e.target.value);
            }}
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
                      onClick={() => {
                        setDone(null);
                        setWho({ staffId: s.staff_id, name: s.name });
                      }}
                    >
                      <span className="money-strong">{s.name}</span>
                      <span className="money-amount">{money(s.cash_in_hand)}</span>
                      {s.overdue > 0 ? (
                        <Badge tone="danger" glyph={<Icon name="alert" size={12} />}>
                          {t("money.receive.overdue", { amount: money(s.overdue) })}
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
  onDone,
  onBack,
}: {
  branchId: string;
  who: Who;
  money: (n: number) => string;
  actions: ReceiveActions;
  onDone: (text: string) => void;
  onBack: () => void;
}) {
  const formats = useFormats();
  const [detail, setDetail] = useState<HolderDetail | null>(null);
  const [counted, setCounted] = useState("");
  const [key, setKey] = useState(newKey);
  const [started, setStarted] = useState<StartedHandover | null>(null);
  const [attempt, setAttempt] = useState<Attempt | null>(null);
  const [skew, setSkew] = useState(0);
  const [now, setNow] = useState(() => Date.now());
  const { busy, errors, run } = useAction(false);

  useEffect(() => {
    void actions
      .detail({ branchId, staffId: who.staffId, driverId: who.driverId })
      .then((d) => {
        setDetail(d);
        if (d) setCounted(String(d.cash_in_hand));
      })
      .catch(() => setDetail(null));
  }, [actions, branchId, who]);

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
      void actions.attempt(attemptId).then((a) => {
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
          busy={busy}
          doneLabel={false}
          variant="ghost"
          onAction={() =>
            run(() => actions.cancel(started.attempt_id)).then(() => {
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
        <AmountField label={t("money.receive.counted")} value={counted} onChange={setCounted} />
        {parseAmount(counted) && Number(counted) < detail.cash_in_hand ? (
          <p className="money-muted">
            {t("money.receive.partialHint", { left: money(detail.cash_in_hand - Number(counted)) })}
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
          disabled={!parseAmount(counted)}
        >
          {who.driverId
            ? t("money.receive.recordDriver")
            : started
              ? t("money.receive.startAgain")
              : t("money.receive.getCode")}
        </ActionButton>
      </form>
    </div>
  );
}
