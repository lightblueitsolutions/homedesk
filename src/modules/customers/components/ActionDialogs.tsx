"use client";
import { answered, isUnanswered, keyedAnswer } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { ActionButton, Button, Dialog, Input } from "@/core/ui";
import { Field } from "./Field";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { Segmented } from "./Segmented";
import { errorText } from "./format";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { isCompleteMobile, normalisePhone } from "../lib/phone";
import {
  CustomersError,
  type Customer,
  type CustomerListRow,
  type MergePreview,
  type OpenWorkAnswer,
} from "../types";
import { displayPhone } from "@/core/phone";
import { useFormats } from "@/core/regional/RegionalProvider";

/** Change mobile (Branch Manager, Owner): reason required; an existing number offers Merge. */
type ChangeMobileProps = {
  open: boolean;
  customer: Customer;
  onClose: () => void;
  onChanged: () => void;
  onOfferMerge: (otherId: string) => void;
};

export function ChangeMobileDialog(props: ChangeMobileProps) {
  return props.open ? <ChangeMobileBody {...props} /> : null;
}

function ChangeMobileBody({ open, customer, onClose, onChanged, onOfferMerge }: ChangeMobileProps) {
  const { repo, viewer, mobileCode } = useCustomers();
  const t = useLabelled();
  const [mobile, setMobile] = useState("");
  const [reason, setReason] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [otherId, setOtherId] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  // A code to the new number (Phase 3 section 14): its id once sent, and what is typed.
  const [otpId, setOtpId] = useState<string | null>(null);
  const [code, setCode] = useState("");
  const sendKey = useRef<string | null>(null);
  const digits = normalisePhone(mobile, viewer.countryCode);
  const ok = isCompleteMobile(digits, viewer.countryCode) && reason.trim().length >= 3;
  const codeOk = /^[0-9]{6}$/.test(code.replace(/\s+/g, ""));

  const refused = (r: { errors: string[]; otherCustomerId?: string }) => {
    if (r.otherCustomerId) {
      setOtherId(r.otherCustomerId);
      setError(t("customers.changeMobile.belongsToOther"));
    } else setError(r.errors.map((e) => t(`smsOptions.errors.${e}`)).join(" "));
  };
  const sendCode = async () => {
    if (!mobileCode) return;
    sendKey.current ??= crypto.randomUUID();
    const requestKey = sendKey.current;
    const r = await answered(() =>
      mobileCode.sendCode({ customerId: customer.id, newMobile: digits!, requestKey }),
    );
    sendKey.current = null;
    if (r.ok && r.data.otpId) {
      setOtpId(r.data.otpId);
      setCode("");
    } else if (!r.ok) refused(isUnanswered(r) ? { errors: ["code_no_answer"] } : r);
  };
  const save = async () => {
    setBusy(true);
    setError(null);
    try {
      if (mobileCode) {
        const r = await keyedAnswer(
          mobileCode.change,
          "ChangeMobileBody.mobileCode.change",
        )({
          customerId: customer.id,
          newMobile: digits!,
          reason: reason.trim(),
          ...(otpId ? { otpId, code: code.replace(/\s+/g, "") } : {}),
        });
        if (r.ok) {
          onChanged();
          onClose();
        } else if (!otpId && r.errors.includes("mobile_code_required")) await sendCode();
        else refused(r);
        return;
      }
      await repo.changeMobile(customer.id, digits!, reason.trim());
      onChanged();
      onClose();
    } catch (e) {
      if (e instanceof CustomersError && e.code === "23505" && e.hint) {
        setOtherId(e.hint);
        setError(t("customers.changeMobile.belongsToOther"));
      } else setError(errorText(e));
    } finally {
      setBusy(false);
    }
  };
  return (
    <Dialog
      open={open}
      onClose={onClose}
      title={t("customers.changeMobile.title")}
      description={t("customers.changeMobile.description", {
        mobile: displayPhone(customer.mobile),
      })}
      footer={
        <div className="cust-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("customers.common.cancel")}
          </Button>
          {otherId ? (
            <Button variant="primary" onClick={() => onOfferMerge(otherId)}>
              {t("customers.changeMobile.mergeInstead")}
            </Button>
          ) : (
            <ActionButton
              busy={busy}
              doneLabel={false}
              variant="primary"
              disabled={!ok || (otpId !== null && !codeOk)}
              onAction={() => save()}
            >
              {otpId ? t("smsOptions.mobile.confirm") : t("customers.changeMobile.save")}
            </ActionButton>
          )}
        </div>
      }
    >
      <div className="cust-form">
        <Field label={t("customers.changeMobile.newMobile")} required>
          <PhoneInput
            value={mobile}
            defaultCode={viewer.countryCode}
            onChange={(v) => (setMobile(v), setOtherId(null), setOtpId(null))}
          />
        </Field>
        <Field
          label={t("customers.common.reason")}
          required
          hint={t("customers.common.reasonHint")}
        >
          <textarea
            className="cust-textarea"
            rows={2}
            maxLength={300}
            value={reason}
            onChange={(e) => setReason(e.target.value)}
          />
        </Field>
        {otpId ? (
          <>
            <p className="cust-muted" role="status">
              {t("smsOptions.mobile.codeSent")}
            </p>
            <Field
              label={t("smsOptions.mobile.code")}
              hint={t("smsOptions.mobile.codeHint")}
              required
            >
              <Input
                inputMode="numeric"
                autoComplete="one-time-code"
                maxLength={7}
                mono
                value={code}
                onChange={(e) => setCode(e.target.value)}
              />
            </Field>
            <div>
              <ActionButton
                busy={busy}
                doneLabel={false}
                size="sm"
                variant="ghost"
                onAction={() => sendCode()}
              >
                {t("smsOptions.mobile.resend")}
              </ActionButton>
            </div>
          </>
        ) : null}
        {error ? (
          <p className="cust-error" role="alert">
            {error}
          </p>
        ) : null}
      </div>
    </Dialog>
  );
}

const MOVE_KINDS = [
  "customer_addresses",
  "customer_notes",
  "customer_flags",
  "attachments",
] as const;

/** Merge (Owner, Branch Manager): pick the record to keep, preview what moves, give a reason. */
type MergeProps = {
  open: boolean;
  customer: Customer;
  presetOtherId?: string | null;
  onClose: () => void;
  onMerged: (keptId: string) => void;
};

export function MergeDialog(props: MergeProps) {
  return props.open ? <MergeBody {...props} /> : null;
}

function MergeBody({ open, customer, presetOtherId, onClose, onMerged }: MergeProps) {
  const { repo } = useCustomers();
  const t = useLabelled();
  const [query, setQuery] = useState("");
  const [results, setResults] = useState<CustomerListRow[]>([]);
  const [other, setOther] = useState<{ id: string; name: string; mobile: string | null } | null>(
    null,
  );
  const [keep, setKeep] = useState<"this" | "other">("this");
  const [preview, setPreview] = useState<{ key: string; data: MergePreview } | null>(null);
  const [reason, setReason] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    if (presetOtherId)
      repo
        .get(presetOtherId)
        .then(
          (d) =>
            d && setOther({ id: d.customer.id, name: d.customer.name, mobile: d.customer.mobile }),
        );
  }, [presetOtherId, repo]);

  const searching = !other && query.trim().length >= 2;
  useEffect(() => {
    if (!searching) return;
    let live = true;
    const timer = setTimeout(() => {
      repo
        .find({ query, limit: 8 })
        .then(
          (r) => live && setResults(r.filter((x) => x.id !== customer.id && x.status === "active")),
        )
        .catch(() => live && setResults([]));
    }, 200);
    return () => {
      live = false;
      clearTimeout(timer);
    };
  }, [searching, query, repo, customer.id]);
  const shownResults = searching ? results : [];

  const keepId = other ? (keep === "this" ? customer.id : other.id) : null;
  const mergeId = other ? (keep === "this" ? other.id : customer.id) : null;

  const pairKey = keepId && mergeId ? `${keepId}>${mergeId}` : null;
  useEffect(() => {
    if (!keepId || !mergeId) return;
    repo
      .mergePreview(keepId, mergeId)
      .then((data) => setPreview({ key: `${keepId}>${mergeId}`, data }))
      .catch((e) => setError(errorText(e)));
  }, [repo, keepId, mergeId]);
  const shownPreview = preview && preview.key === pairKey ? preview.data : null;

  return (
    <Dialog
      open={open}
      onClose={onClose}
      size="wide"
      title={t("customers.merge.title")}
      description={t("customers.merge.description")}
      footer={
        <div className="cust-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("customers.common.cancel")}
          </Button>
          <ActionButton
            busy={busy}
            doneLabel={false}
            variant="danger"
            disabled={!keepId || !mergeId || reason.trim().length < 3}
            onAction={async () => {
              setBusy(true);
              setError(null);
              try {
                await repo.merge(keepId!, mergeId!, reason.trim());
                onMerged(keepId!);
              } catch (e) {
                setError(errorText(e));
              } finally {
                setBusy(false);
              }
            }}
          >
            {t("customers.merge.confirm")}
          </ActionButton>
        </div>
      }
    >
      <div className="cust-form">
        {!other ? (
          <>
            <Field label={t("customers.merge.find")} hint={t("customers.merge.findHint")}>
              <Input
                type="search"
                value={query}
                autoFocus
                onChange={(e) => setQuery(e.target.value)}
              />
            </Field>
            <ul className="cust-pick">
              {shownResults.map((r) => (
                <li key={r.id}>
                  <button
                    type="button"
                    className="cust-pick__btn hd-focusable"
                    onClick={() => setOther(r)}
                  >
                    <strong>{r.name}</strong>
                    <span className="cust-muted">{displayPhone(r.mobile)}</span>
                  </button>
                </li>
              ))}
            </ul>
          </>
        ) : (
          <>
            <Field label={t("customers.merge.keep")}>
              <Segmented<"this" | "other">
                label={t("customers.merge.keep")}
                value={keep}
                onChange={setKeep}
                options={[
                  { value: "this", label: `${customer.name} · ${displayPhone(customer.mobile)}` },
                  { value: "other", label: `${other.name} · ${displayPhone(other.mobile)}` },
                ]}
              />
            </Field>
            {shownPreview ? (
              <div className="cust-preview">
                <p>{t("customers.merge.moves")}</p>
                <ul>
                  {MOVE_KINDS.map((k) => (
                    <li key={k}>
                      {t(`customers.merge.kinds.${k}`, { n: shownPreview.moves[k] ?? 0 })}
                    </li>
                  ))}
                  {Object.entries(shownPreview.moves)
                    .filter(([k]) => !(MOVE_KINDS as readonly string[]).includes(k))
                    .map(([k, n]) => (
                      <li key={k}>
                        {t("customers.merge.kinds.other", { kind: k.replace(/_/g, " "), n })}
                      </li>
                    ))}
                </ul>
                <p className="cust-warn">{t("customers.merge.cannotUndo")}</p>
              </div>
            ) : null}
            <Field
              label={t("customers.common.reason")}
              required
              hint={t("customers.common.reasonHint")}
            >
              <textarea
                className="cust-textarea"
                rows={2}
                maxLength={300}
                value={reason}
                onChange={(e) => setReason(e.target.value)}
              />
            </Field>
          </>
        )}
        {error ? (
          <p className="cust-error" role="alert">
            {error}
          </p>
        ) : null}
      </div>
    </Dialog>
  );
}

/**
 * Anonymise (Owner): reason, and the word REMOVE typed to confirm. Cannot be undone. While an order
 * or a lead is still open there is nothing to confirm: the dialog names them instead (DL-6048).
 */
type AnonymiseProps = {
  open: boolean;
  customer: Customer;
  onClose: () => void;
  onDone: () => void;
};

export function AnonymiseDialog(props: AnonymiseProps) {
  return props.open ? <AnonymiseBody {...props} /> : null;
}

function AnonymiseBody({ open, customer, onClose, onDone }: AnonymiseProps) {
  const { repo } = useCustomers();
  const t = useLabelled();
  const [reason, setReason] = useState("");
  const [word, setWord] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [work, setWork] = useState<OpenWorkAnswer | null>(null);
  useEffect(() => {
    let live = true;
    repo
      .openWork(customer.id)
      .then((answer) => live && setWork(answer))
      // The list could not be read: the removal itself still refuses and names the open work.
      .catch(() => live && setWork({ work: [], not_shown: 0 }));
    return () => {
      live = false;
    };
  }, [repo, customer.id]);
  if (work && work.work.length + work.not_shown > 0)
    return <OpenWorkDialog open={open} answer={work} onClose={onClose} />;
  return (
    <Dialog
      open={open}
      onClose={onClose}
      title={t("customers.anonymise.title")}
      description={t("customers.anonymise.description", { name: customer.name })}
      footer={
        <div className="cust-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("customers.common.cancel")}
          </Button>
          <ActionButton
            busy={busy}
            doneLabel={false}
            variant="danger"
            disabled={word !== "REMOVE" || reason.trim().length < 3}
            onAction={async () => {
              setBusy(true);
              setError(null);
              try {
                await repo.anonymise(customer.id, reason.trim(), word);
                onDone();
                onClose();
              } catch (e) {
                setError(errorText(e));
              } finally {
                setBusy(false);
              }
            }}
          >
            {t("customers.anonymise.confirm")}
          </ActionButton>
        </div>
      }
    >
      <div className="cust-form">
        <p className="cust-warn">{t("customers.anonymise.warning")}</p>
        <Field
          label={t("customers.common.reason")}
          required
          hint={t("customers.common.reasonHint")}
        >
          <textarea
            className="cust-textarea"
            rows={2}
            maxLength={300}
            value={reason}
            onChange={(e) => setReason(e.target.value)}
          />
        </Field>
        <Field label={t("customers.anonymise.typeWord")} required>
          <Input value={word} autoComplete="off" mono onChange={(e) => setWord(e.target.value)} />
        </Field>
        {error ? (
          <p className="cust-error" role="alert">
            {error}
          </p>
        ) : null}
      </div>
    </Dialog>
  );
}

function OpenWorkDialog({
  open,
  answer,
  onClose,
}: {
  open: boolean;
  answer: OpenWorkAnswer;
  onClose: () => void;
}) {
  const t = useLabelled();
  const formats = useFormats();
  return (
    <Dialog
      open={open}
      onClose={onClose}
      title={t("customers.anonymise.openTitle")}
      description={t("customers.anonymise.openText")}
      footer={
        <div className="cust-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("customers.common.back")}
          </Button>
        </div>
      }
    >
      <ul className="cust-list">
        {answer.work.map((w) => {
          const name = w.number ?? t("customers.anonymise.openLead");
          return (
            <li key={w.id} className="cust-list__item">
              <div className="cust-list__main">
                {w.can_open ? (
                  <Link href={w.kind === "order" ? `/jobs/${w.id}` : `/leads/${w.id}`}>{name}</Link>
                ) : (
                  <span>{name}</span>
                )}
                <span className="cust-muted">
                  {t("customers.anonymise.openSince", {
                    branch: w.branch_name,
                    date: formats.date(w.since),
                  })}
                </span>
              </div>
            </li>
          );
        })}
      </ul>
      {answer.not_shown > 0 ? (
        <p className="cust-muted">
          {t("customers.anonymise.openOthers", { count: answer.not_shown })}
        </p>
      ) : null}
    </Dialog>
  );
}
