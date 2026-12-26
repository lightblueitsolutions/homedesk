"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Button, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { parsePoints, type PointsErrorKey, type PointsForJob, type PointsResult } from "../model";
import { PointsErrors, newKey } from "./Feedback";
import "./loyalty.css";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface PointsJobActions {
  sendCode: (input: unknown) => Promise<PointsResult<{ otpId: string }>>;
  redeem: (input: unknown) => Promise<PointsResult<{ id: string; points: number; left: number }>>;
  giveBack: ((input: unknown) => Promise<PointsResult<unknown>>) | null;
  /** "Give the advance back as points" on a cancelled job ("Record payments"); null without it. */
  advance: ((input: unknown) => Promise<PointsResult<{ points: number }>>) | null;
}

type Ready = Extract<PointsForJob, { may_use: true }>;

/** "Give points back" under one points payment line ("Make corrections"). */
function GiveBack({
  line,
  giveBack,
}: {
  line: Ready["lines"][number];
  giveBack: NonNullable<PointsJobActions["giveBack"]>;
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [points, setPoints] = useState(String(line.left));
  const [reason, setReason] = useState("");
  const [key, setKey] = useState(newKey);
  const [errors, setErrors] = useState<PointsErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  if (line.left <= 0) return null;
  if (!open)
    return (
      <Button variant="ghost" size="sm" onClick={() => setOpen(true)}>
        {t("loyalty.job.giveBack")}
      </Button>
    );
  const submit = async () => {
    const local: PointsErrorKey[] = [];
    if (!parsePoints(points)) local.push("amount_invalid");
    if (!reason.trim()) local.push("reason_required");
    if (local.length) return setErrors(local);
    setBusy(true);
    const r = await giveBack({ paymentId: line.id, points, reason, requestKey: key });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setKey(newKey());
    setOpen(false);
    router.refresh();
  };
  return (
    <form
      className="pts-form"
      aria-label={t("loyalty.job.giveBack")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <Field label={t("loyalty.common.points")}>
        <Input inputMode="decimal" value={points} onChange={(e) => setPoints(e.target.value)} />
      </Field>
      <Field label={t("loyalty.common.reason")}>
        <Input maxLength={300} value={reason} onChange={(e) => setReason(e.target.value)} />
      </Field>
      <div className="pts-actions">
        <Button type="submit" variant="primary" disabled={busy}>
          {t("loyalty.job.giveBackSave")}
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
 * The money advance of a cancelled job (paid above its bill) given back as points
 * that never expire, instead of cash (section 4.2 "Advance points", DL-940).
 */
function AdvanceToPoints({
  jobId,
  above,
  advance,
}: {
  jobId: string;
  above: number;
  advance: NonNullable<PointsJobActions["advance"]>;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [points, setPoints] = useState(String(above));
  const [reason, setReason] = useState("");
  const [key, setKey] = useState(newKey);
  const [errors, setErrors] = useState<PointsErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  if (!open)
    return (
      <div className="pts-form">
        <p className="pts-muted">
          {t("loyalty.job.advanceHint", { amount: formats.points(above) })}
        </p>
        <div className="pts-actions">
          <Button variant="secondary" onClick={() => setOpen(true)}>
            {t("loyalty.job.advance")}
          </Button>
        </div>
      </div>
    );
  const submit = async () => {
    const local: PointsErrorKey[] = [];
    const p = parsePoints(points);
    if (!p) local.push("amount_invalid");
    else if (Number(p) > above) local.push("more_than_paid");
    if (!reason.trim()) local.push("reason_required");
    if (local.length) return setErrors(local);
    setBusy(true);
    const r = await advance({ jobId, points: p, reason, requestKey: key });
    setBusy(false);
    if (!r.ok) {
      setKey(newKey());
      return setErrors(r.errors);
    }
    setKey(newKey());
    setOpen(false);
    router.refresh();
  };
  return (
    <form
      className="pts-form"
      aria-label={t("loyalty.job.advance")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <Field label={t("loyalty.common.points")} hint={t("loyalty.job.advanceNeverExpire")}>
        <Input inputMode="decimal" value={points} onChange={(e) => setPoints(e.target.value)} />
      </Field>
      <Field label={t("loyalty.common.reason")}>
        <Input maxLength={300} value={reason} onChange={(e) => setReason(e.target.value)} />
      </Field>
      <div className="pts-actions">
        <Button type="submit" variant="primary" disabled={busy}>
          {t("loyalty.job.advanceSave")}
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
 * The job sheet's "Loyalty points" card (section 4.2): what the customer can use, and "Use points"
 * with the customer's code (sent by SMS to their own number). When no SMS can be sent, a manager
 * uses points without a code (assumption 03-4); anyone else is told to ask one.
 */
export function PointsJobCard({
  jobId,
  data,
  due,
  open: jobOpen,
  actions,
}: {
  jobId: string;
  data: PointsForJob;
  /** What the bill still owes: points never pay more. */
  due: number;
  /** The job is not completed or cancelled. */
  open: boolean;
  actions: PointsJobActions;
}) {
  const formats = useFormats();
  const router = useRouter();
  const ready = data.is_on && data.may_use ? data : null;
  const max = ready ? Math.min(ready.available, Math.max(due, 0)) : 0;
  const [points, setPoints] = useState(max > 0 ? String(max) : "");
  const [otpId, setOtpId] = useState<string | null>(null);
  const [code, setCode] = useState("");
  const [sendKey, setSendKey] = useState(newKey);
  const [useKey, setUseKey] = useState(newKey);
  const [errors, setErrors] = useState<PointsErrorKey[]>([]);
  const [done, setDone] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  // Paid above the bill on a closed job: can be given back as points.
  const above = !jobOpen && due < 0 && actions.advance ? Math.round(-due * 100) / 100 : 0;
  if (!ready) return null;
  if (ready.available <= 0 && ready.lines.length === 0 && above <= 0) return null;

  const send = async () => {
    setDone(null);
    setBusy(true);
    const r = await actions.sendCode({ jobId, requestKey: sendKey });
    setBusy(false);
    setSendKey(newKey());
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setOtpId(r.data.otpId);
  };

  const use = async () => {
    setDone(null);
    const p = parsePoints(points);
    const local: PointsErrorKey[] = [];
    if (!p) local.push("amount_invalid");
    else if (Number(p) > ready.available) local.push("points_not_enough");
    else if (Number(p) > due) local.push("more_than_due");
    else if (Number(p) < ready.min_redeem) local.push("points_below_minimum");
    if (otpId && !/^[0-9]{6}$/.test(code.trim())) local.push("points_code_invalid");
    if (local.length) return setErrors(local);
    setBusy(true);
    const r = await actions.redeem({
      jobId,
      points: p,
      requestKey: useKey,
      ...(otpId ? { otpId, code: code.trim() } : {}),
    });
    setBusy(false);
    if (!r.ok) {
      // A wrong code may be typed again; anything else needs a fresh tap.
      if (!r.errors.includes("points_code_wrong")) setUseKey(newKey());
      if (r.errors.some((e) => e.startsWith("points_code_") && e !== "points_code_wrong"))
        setOtpId(null);
      return setErrors(r.errors);
    }
    setErrors([]);
    setOtpId(null);
    setCode("");
    setUseKey(newKey());
    setDone(t("loyalty.job.used", { points: formats.points(r.data.points) }));
    router.refresh();
  };

  const canUse = jobOpen && !ready.is_number_pending && ready.available > 0 && due > 0;
  const noSms = !ready.can_send_code;

  return (
    <section className="pts-panel" aria-labelledby="pts-job-title">
      <h2 id="pts-job-title" className="pts-title">
        {t("loyalty.job.title")}
      </h2>
      <dl className="pts-facts">
        <div>
          <dt>{t("loyalty.card.available")}</dt>
          <dd>{formats.points(ready.available)}</dd>
        </div>
      </dl>
      {ready.is_number_pending ? (
        <p className="pts-muted">{t("loyalty.errors.points_number_pending")}</p>
      ) : null}
      {canUse ? (
        <form
          data-acts-at-once=""
          className="pts-form"
          aria-label={t("loyalty.job.use")}
          onSubmit={(e) => {
            e.preventDefault();
            void use();
          }}
        >
          <Field
            label={t("loyalty.job.howMany")}
            hint={t("loyalty.job.howManyHint", { max: formats.points(max) })}
          >
            <Input inputMode="decimal" value={points} onChange={(e) => setPoints(e.target.value)} />
          </Field>
          {noSms ? (
            <p className="pts-muted">
              {ready.is_manager ? t("loyalty.job.noSmsManager") : t("loyalty.job.noSmsAsk")}
            </p>
          ) : otpId ? (
            <Field
              label={t("loyalty.job.code")}
              hint={t("loyalty.job.codeHint", { mobile: ready.mobile_masked ?? "" })}
            >
              <Input
                inputMode="numeric"
                autoComplete="one-time-code"
                maxLength={6}
                value={code}
                onChange={(e) => setCode(e.target.value.replace(/[^0-9]/g, ""))}
              />
            </Field>
          ) : (
            <p className="pts-muted">
              {t("loyalty.job.sendHint", { mobile: ready.mobile_masked ?? "" })}
            </p>
          )}
          <div className="pts-actions">
            {!noSms && !otpId ? (
              <Button actsAtOnce variant="primary" disabled={busy} onClick={() => void send()}>
                {t("loyalty.job.send")}
              </Button>
            ) : null}
            {!noSms && otpId ? (
              <>
                <Button type="submit" variant="primary" disabled={busy}>
                  {t("loyalty.job.use")}
                </Button>
                <Button variant="ghost" disabled={busy} onClick={() => void send()}>
                  {t("loyalty.job.resend")}
                </Button>
              </>
            ) : null}
            {noSms && ready.is_manager ? (
              <Button type="submit" variant="primary" disabled={busy}>
                {t("loyalty.job.useAsManager")}
              </Button>
            ) : null}
          </div>
        </form>
      ) : null}
      {above > 0 && actions.advance && !ready.is_number_pending ? (
        <AdvanceToPoints jobId={jobId} above={above} advance={actions.advance} />
      ) : null}
      <PointsErrors errors={errors} />
      {done ? (
        <p className="pts-ok" role="status">
          {done}
        </p>
      ) : null}
      {ready.lines.length ? (
        <ul className="pts-list" aria-label={t("loyalty.job.lines")}>
          {ready.lines.map((l) => (
            <li key={l.id} className="pts-row">
              <span>
                {t("loyalty.job.line", { points: formats.points(l.amount) })}
                {l.left < l.amount ? (
                  <span className="pts-muted">
                    {t("loyalty.job.lineLeft", { left: formats.points(l.left) })}
                  </span>
                ) : null}
              </span>
              {actions.giveBack ? <GiveBack line={l} giveBack={actions.giveBack} /> : null}
            </li>
          ))}
        </ul>
      ) : null}
    </section>
  );
}
