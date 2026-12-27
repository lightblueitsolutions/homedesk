"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { ActionButton, Badge, Icon } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  cleanCode,
  secondsLeft,
  type ConfirmOutcome,
  type MoneyResult,
  type MyCash,
} from "../model";
import { MoneyErrors, useAction, WithoutCode } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface FieldCashActions {
  refresh: () => Promise<MyCash | null>;
  confirm: (input: { attemptId: string; code: string }) => Promise<MoneyResult<ConfirmOutcome>>;
}

/**
 * Field staff: my cash in hand, and handing it over (Phase 1 section 9.5), phone first. The desk
 * counts the cash and shows a 6-digit code; this screen has one main action: type that code.
 * It checks for a waiting handover every few seconds, so the code box appears by itself.
 */
export function FieldCashScreen({
  initial,
  currency,
  actions,
}: {
  initial: MyCash;
  currency: string;
  actions: FieldCashActions;
}) {
  const formats = useFormats();
  const [cash, setCash] = useState(initial);
  // The typed code belongs to one handover attempt: a new attempt starts with an empty box.
  const [typed, setTyped] = useState<{ attemptId: string | null; code: string }>({
    attemptId: null,
    code: "",
  });
  const [note, setNote] = useState<null | { tone: "ok" | "bad"; text: string }>(null);
  const [skew, setSkew] = useState(() => Date.parse(initial.server_time) - Date.now());
  const [now, setNow] = useState(() => Date.now());
  const { busy, errors, run } = useAction(false);
  const money = (n: number) => formats.money(n, currency);
  const codeRef = useRef<HTMLInputElement>(null);
  const waiting = cash.waiting;

  const reload = useCallback(async () => {
    const next = await actions.refresh().catch(() => null);
    if (next) {
      setCash(next);
      setSkew(Date.parse(next.server_time) - Date.now());
    }
  }, [actions]);

  useEffect(() => {
    const tick = setInterval(() => setNow(Date.now()), 1000);
    const poll = setInterval(
      () => {
        if (document.visibilityState === "visible") void reload();
      },
      waiting ? 3000 : 5000,
    );
    return () => {
      clearInterval(tick);
      clearInterval(poll);
    };
  }, [reload, waiting]);

  const waitingId = waiting?.attempt_id ?? null;
  const code = typed.attemptId === waitingId ? typed.code : "";
  const setCode = (next: string) => setTyped({ attemptId: waitingId, code: next });

  const left = waiting ? secondsLeft(waiting.expires_at, now + skew) : 0;

  const submit = async () => {
    if (!waiting || code.length !== 6) return;
    const r = await run(() => actions.confirm({ attemptId: waiting.attempt_id, code }));
    if (!r) return;
    if (r.outcome === "confirmed") {
      setNote({
        tone: "ok",
        text: t("money.field.done", {
          amount: money(r.amount),
          from: r.from_name,
          to: r.to_name,
          time: formats.time(r.confirmed_at),
        }),
      });
    } else if (r.outcome === "wrong_code") {
      setNote({ tone: "bad", text: t("money.field.wrongCode", { count: r.tries_left }) });
    } else {
      setNote({ tone: "bad", text: t(`money.field.outcome.${r.outcome}`) });
    }
    setCode("");
    await reload();
  };

  return (
    <div className="app-stack money-field">
      <h1 className="heading">{t("money.field.title")}</h1>

      <div className="money-hero" aria-live="polite">
        <span className="money-hero__label">{t("money.field.inHand")}</span>
        <span className="money-hero__value">{money(cash.cash_in_hand)}</span>
        {cash.overdue > 0 ? (
          <Badge tone="danger" glyph={<Icon name="alert" size={12} />}>
            {t("money.field.overdue", {
              amount: money(cash.overdue),
              hours: cash.overdue_after_hours,
            })}
          </Badge>
        ) : null}
      </div>

      {(cash.day_closed ?? []).map((d) => (
        <p key={`${d.branch} ${d.day}`} className="money-note money-note--bad" role="status">
          {t("money.field.dayClosed", {
            branch: d.branch,
            day: formats.day(d.day),
            amount: money(d.amount),
          })}
        </p>
      ))}

      {note ? (
        <p className={`money-note money-note--${note.tone}`} role="status">
          {note.text}
        </p>
      ) : null}

      {waiting && left > 0 ? (
        <form
          className="money-code-card"
          onSubmit={(e) => {
            e.preventDefault();
            void submit();
          }}
        >
          <p className="money-code-card__lead">
            {t("money.field.deskCounted", {
              name: waiting.desk_name,
              amount: money(waiting.counted_amount),
            })}
          </p>
          {waiting.counted_amount < waiting.expected_amount ? (
            <p className="money-muted">
              {t("money.field.partial", {
                left: money(waiting.expected_amount - waiting.counted_amount),
              })}
            </p>
          ) : null}
          <label className="money-code-label" htmlFor="money-code">
            {t("money.field.typeCode")}
          </label>
          <input
            id="money-code"
            ref={codeRef}
            autoFocus
            className="money-code-input"
            inputMode="numeric"
            autoComplete="one-time-code"
            pattern="[0-9]{6}"
            maxLength={6}
            value={code}
            onChange={(e) => setCode(cleanCode(e.target.value))}
          />
          <p className="money-muted">{t("money.field.timeLeft", { seconds: left })}</p>
          <MoneyErrors errors={errors} />
          <ActionButton
            busy={busy}
            doneLabel={false}
            type="submit"
            variant="primary"
            size="lg"
            fullWidth
            disabled={code.length !== 6}
          >
            {t("money.field.confirm", { amount: money(waiting.counted_amount) })}
          </ActionButton>
        </form>
      ) : cash.cash_in_hand > 0 ? (
        <p className="money-hint">{t("money.field.howTo")}</p>
      ) : (
        <p className="money-hint">{t("money.field.nothing")}</p>
      )}

      {cash.held.length ? (
        <section className="money-section">
          <h2 className="money-section__title">{t("money.field.fromJobs")}</h2>
          <ul className="money-list">
            {cash.held.map((h) => (
              <li key={h.payment_id} className="money-item">
                <div className="money-item__main">
                  <span className="money-mono">{h.job_number}</span>
                  <span className="money-muted">{formats.dateTime(h.collected_at)}</span>
                  <span className="money-amount">{money(h.amount)}</span>
                </div>
                {h.recorded_by ? (
                  <p className="money-muted">
                    {t("money.field.recordedBy", { name: h.recorded_by })}
                  </p>
                ) : null}
              </li>
            ))}
          </ul>
        </section>
      ) : null}

      {cash.recent.length ? (
        <section className="money-section">
          <h2 className="money-section__title">{t("money.field.recent")}</h2>
          <ul className="money-list">
            {cash.recent.map((h) => (
              <li key={h.id} className="money-item">
                <div className="money-item__main">
                  <span>
                    {h.kind === "reverse"
                      ? t("money.field.reversed")
                      : t("money.field.handedTo", { name: h.to_name })}
                  </span>
                  {h.is_without_code ? (
                    <WithoutCode amount={h.amount} expected={h.expected_amount} money={money} />
                  ) : null}
                  <span className="money-muted">{formats.dateTime(h.at)}</span>
                  <span className="money-amount">
                    {money(h.kind === "reverse" ? -h.amount : h.amount)}
                  </span>
                </div>
              </li>
            ))}
          </ul>
        </section>
      ) : null}
    </div>
  );
}
