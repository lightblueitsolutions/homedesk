"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Badge, Button, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatShortDate } from "@/core/dates";
import { Field } from "@/modules/customers/components/Field";
import {
  formatPoints,
  parsePoints,
  type PointsCustomer,
  type PointsErrorKey,
  type PointsResult,
} from "../model";
import { PointsErrors, newKey } from "./Feedback";
import "./loyalty.css";

type Correct = (input: unknown) => Promise<PointsResult<{ balance: number }>>;

/** "Add points" / "Take away points" by hand, with a reason ("Manage loyalty settings"). */
function CorrectForm({ customerId, correct }: { customerId: string; correct: Correct }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [direction, setDirection] = useState<"plus" | "minus">("plus");
  const [points, setPoints] = useState("");
  const [reason, setReason] = useState("");
  const [key, setKey] = useState(newKey);
  const [errors, setErrors] = useState<PointsErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  if (!open)
    return (
      <div className="pts-actions">
        <Button variant="secondary" size="sm" onClick={() => setOpen(true)}>
          {t("loyalty.correct.open")}
        </Button>
      </div>
    );
  const submit = async () => {
    const local: PointsErrorKey[] = [];
    if (!parsePoints(points)) local.push("amount_invalid");
    if (!reason.trim()) local.push("reason_required");
    if (local.length) return setErrors(local);
    setBusy(true);
    const r = await correct({ customerId, direction, points, reason, requestKey: key });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setPoints("");
    setReason("");
    setKey(newKey());
    setOpen(false);
    router.refresh();
  };
  return (
    <form
      className="pts-form"
      aria-label={t("loyalty.correct.title")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <div className="pts-seg" role="group" aria-label={t("loyalty.correct.direction")}>
        {(["plus", "minus"] as const).map((d) => (
          <Button
            key={d}
            size="sm"
            variant={direction === d ? "primary" : "secondary"}
            onClick={() => setDirection(d)}
          >
            {t(`loyalty.correct.${d}`)}
          </Button>
        ))}
      </div>
      <Field label={t("loyalty.common.points")}>
        <Input inputMode="decimal" value={points} onChange={(e) => setPoints(e.target.value)} />
      </Field>
      <Field label={t("loyalty.common.reason")}>
        <Input maxLength={300} value={reason} onChange={(e) => setReason(e.target.value)} />
      </Field>
      <div className="pts-actions">
        <Button type="submit" variant="primary" disabled={busy}>
          {t("loyalty.correct.save")}
        </Button>
        <Button variant="ghost" onClick={() => setOpen(false)}>
          {t("loyalty.common.cancel")}
        </Button>
      </div>
      <PointsErrors errors={errors} />
    </form>
  );
}

/**
 * Customer 360, Loyalty points (section 4.2): balance (red below zero), what can be used today,
 * what expires soon with a WhatsApp reminder the person opens themselves, live batches with their
 * expiry, and the newest entries. Points are never edited or deleted.
 */
export function PointsCard({
  customerId,
  data,
  timeZone,
  whatsAppMobile,
  correct,
}: {
  customerId: string;
  data: PointsCustomer;
  timeZone: string;
  /** Digits with country code, for the expiry reminder; null hides it. */
  whatsAppMobile: string | null;
  correct: Correct | null;
}) {
  const day = (d: string) => formatShortDate(new Date(`${d}T00:00:00`), timeZone);
  const expiring = data.expiring;
  const reminder =
    expiring && whatsAppMobile
      ? `https://wa.me/${whatsAppMobile}?text=${encodeURIComponent(
          t("loyalty.card.reminderText", {
            points: formatPoints(expiring.points),
            date: day(expiring.on),
          }),
        )}`
      : null;
  return (
    <section className="pts-panel" aria-labelledby="pts-card-title">
      <h2 id="pts-card-title" className="pts-title">
        {t("loyalty.card.title")}
      </h2>
      <dl className="pts-facts">
        <div>
          <dt>{t("loyalty.card.balance")}</dt>
          <dd className={data.balance < 0 ? "pts-negative" : undefined}>
            {formatPoints(data.balance)}
          </dd>
        </div>
        <div>
          <dt>{t("loyalty.card.available")}</dt>
          <dd>{formatPoints(data.available)}</dd>
        </div>
      </dl>
      {data.balance < 0 ? <Badge tone="danger">{t("loyalty.card.negative")}</Badge> : null}
      {expiring ? (
        <div className="pts-actions">
          <Badge tone="warn">
            {t("loyalty.card.expiring", {
              points: formatPoints(expiring.points),
              date: day(expiring.on),
            })}
          </Badge>
          {reminder ? (
            <a className="hd-focusable" href={reminder} target="_blank" rel="noreferrer">
              {t("loyalty.card.remind")}
            </a>
          ) : null}
        </div>
      ) : null}

      {data.batches.length ? (
        <>
          <h3 className="pts-title">{t("loyalty.card.batches")}</h3>
          <ul className="pts-list">
            {data.batches.map((b) => (
              <li key={b.id} className="pts-row">
                <span>
                  {t(`loyalty.kinds.${b.kind}`)}
                  <span className="pts-muted">
                    {b.expires_on
                      ? t("loyalty.card.expiresOn", { date: day(b.expires_on) })
                      : t("loyalty.card.neverExpires")}
                  </span>
                </span>
                <span className={`pts-num${b.left < 0 ? " pts-negative" : ""}`}>
                  {formatPoints(b.left)}
                </span>
              </li>
            ))}
          </ul>
        </>
      ) : null}

      <h3 className="pts-title">{t("loyalty.card.history")}</h3>
      {data.entries.length === 0 ? (
        <p className="pts-muted">{t("loyalty.card.empty")}</p>
      ) : (
        <ul className="pts-list">
          {data.entries.map((e) => (
            <li key={e.id} className="pts-row">
              <span>
                {t(`loyalty.kinds.${e.kind}`)}
                <span className="pts-muted">
                  {formatShortDate(new Date(e.created_at), timeZone)}
                  {e.job_number ? t("loyalty.card.onJob", { job: e.job_number }) : null}
                  {e.reason ? t("loyalty.card.because", { reason: e.reason }) : null}
                </span>
              </span>
              <span className={`pts-num${e.points < 0 ? " pts-negative" : ""}`}>
                {e.points > 0 ? `+${formatPoints(e.points)}` : formatPoints(e.points)}
              </span>
            </li>
          ))}
        </ul>
      )}
      {correct ? <CorrectForm customerId={customerId} correct={correct} /> : null}
    </section>
  );
}
