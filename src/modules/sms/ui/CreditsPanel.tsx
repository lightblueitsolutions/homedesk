"use client";

import { useRouter } from "next/navigation";
import { useState, useMemo, type ComponentProps } from "react";
import { ActionButton, Badge, Button, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  isLow,
  isNote,
  parseCredits,
  type CreditEntry,
  type SmsCredits,
  type SmsErrorKey,
  type SmsResult,
} from "../model";
import type { CorrectInput, TopUpInput } from "../server/platform-actions";
import { EntryList } from "./EntryList";
import { SmsErrors } from "./Feedback";
import "./sms.css";
import { FALLBACK_REGIONAL } from "@/core/regional/bound";
import { RegionalProvider, useFormats } from "@/core/regional/RegionalProvider";

type Save = (i: TopUpInput) => Promise<SmsResult<{ entry_id: string; balance: number }>>;
type Fix = (i: CorrectInput) => Promise<SmsResult<{ entry_id: string; balance: number }>>;

function localProblems(creditsText: string, note: string): SmsErrorKey[] {
  const out: SmsErrorKey[] = [];
  if (parseCredits(creditsText) === null) out.push("credits_invalid");
  if (!isNote(note)) out.push("note_required");
  return out;
}

/** The super admin's "Correct" form under one ledger entry: add or take away credits, with a note. */
function CorrectForm({
  tenantId,
  entry,
  correct,
  onDone,
}: {
  tenantId: string;
  entry: CreditEntry;
  correct: Fix;
  onDone: () => void;
}) {
  const [open, setOpen] = useState(false);
  const [direction, setDirection] = useState<"plus" | "minus">("minus");
  const [amount, setAmount] = useState("");
  const [note, setNote] = useState("");
  const [key, setKey] = useState(() => crypto.randomUUID());
  const [errors, setErrors] = useState<SmsErrorKey[]>([]);
  const [busy, setBusy] = useState(false);

  if (!open)
    return (
      <Button variant="ghost" size="sm" onClick={() => setOpen(true)}>
        {t("sms.correct.open")}
      </Button>
    );

  const submit = async () => {
    const problems = localProblems(amount, note);
    if (problems.length) return setErrors(problems);
    setBusy(true);
    const r = await correct({
      tenantId,
      entryId: entry.id,
      direction,
      credits: amount,
      note,
      requestKey: key,
    });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setOpen(false);
    setAmount("");
    setNote("");
    setKey(crypto.randomUUID());
    onDone();
  };

  return (
    <form
      className="sms-form"
      aria-label={t("sms.correct.title")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <div className="sms-seg" role="group" aria-label={t("sms.correct.direction")}>
        {(["plus", "minus"] as const).map((d) => (
          <Button
            key={d}
            size="sm"
            variant={direction === d ? "primary" : "secondary"}
            onClick={() => setDirection(d)}
          >
            {t(`sms.correct.${d}`)}
          </Button>
        ))}
      </div>
      <Field label={t("sms.topUp.credits")}>
        <Input inputMode="numeric" value={amount} onChange={(e) => setAmount(e.target.value)} />
      </Field>
      <Field label={t("sms.topUp.note")}>
        <Input maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} />
      </Field>
      <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
        {t("sms.correct.save")}
      </ActionButton>
      <Button variant="ghost" onClick={() => setOpen(false)}>
        {t("sms.correct.cancel")}
      </Button>
      <div className="sms-row__wide">
        <SmsErrors errors={errors} />
      </div>
    </form>
  );
}

function Panel({
  tenantId,
  initial,
  topUp,
  correct,
  readOnly = false,
}: {
  tenantId: string;
  initial: SmsCredits | null;
  topUp: Save;
  correct: Fix;
  /** Support (Phase 4 section 3.1): balance and ledger only, no top-up or correct controls. */
  readOnly?: boolean;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [amount, setAmount] = useState("");
  const [note, setNote] = useState("");
  const [key, setKey] = useState(() => crypto.randomUUID());
  const [errors, setErrors] = useState<SmsErrorKey[]>([]);
  const [saved, setSaved] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  if (!initial) return <p className="sms-muted">{t("sms.loadError")}</p>;

  const submit = async () => {
    setSaved(null);
    const problems = localProblems(amount, note);
    if (problems.length) return setErrors(problems);
    setBusy(true);
    const r = await topUp({ tenantId, credits: amount, note, requestKey: key });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setAmount("");
    setNote("");
    setKey(crypto.randomUUID());
    setSaved(t("sms.topUp.saved", { balance: formats.count(r.data.balance) }));
    router.refresh();
  };

  const low = isLow(initial.balance, initial.lastTopUp);
  return (
    <div className="sms-panel">
      <dl className="sms-facts">
        <div>
          <dt>{t("sms.balance")}</dt>
          <dd>{formats.count(initial.balance)}</dd>
        </div>
        <div>
          <dt>{t("sms.lastTopUp")}</dt>
          <dd>{formats.count(initial.lastTopUp)}</dd>
        </div>
      </dl>
      {initial.balance === 0 ? (
        <Badge tone="danger">{t("sms.state.finished")}</Badge>
      ) : low ? (
        <Badge tone="warn">{t("sms.state.low")}</Badge>
      ) : null}

      {readOnly ? null : (
        <form
          className="sms-form"
          aria-label={t("sms.topUp.title")}
          onSubmit={(e) => {
            e.preventDefault();
            void submit();
          }}
        >
          <Field label={t("sms.topUp.credits")} hint={t("sms.topUp.creditsHint")}>
            <Input inputMode="numeric" value={amount} onChange={(e) => setAmount(e.target.value)} />
          </Field>
          <Field label={t("sms.topUp.note")} hint={t("sms.topUp.noteHint")}>
            <Input maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} />
          </Field>
          <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
            {t("sms.topUp.save")}
          </ActionButton>
        </form>
      )}
      <SmsErrors errors={errors} />
      {saved ? (
        <p className="sms-ok" role="status">
          {saved}
        </p>
      ) : null}

      <h3 className="sms-panel__title">{t("sms.ledger.title")}</h3>
      <EntryList
        entries={initial.entries}
        action={
          readOnly
            ? undefined
            : (e) => (
                <CorrectForm
                  tenantId={tenantId}
                  entry={e}
                  correct={correct}
                  onDone={() => router.refresh()}
                />
              )
        }
      />
    </div>
  );
}

/**
 * Super admin, on a company's page: its SMS balance, a top-up form and the credit ledger with a
 * "Correct" control per entry (section 3.2). The database checks again that only the super admin
 * adds credits, and that the balance never goes below zero.
 */
export function CreditsPanel({
  timeZone,
  ...rest
}: ComponentProps<typeof Panel> & {
  /** The company's. The console itself has no company formats around it. */
  timeZone: string;
}) {
  const settings = useMemo(() => ({ ...FALLBACK_REGIONAL, timeZone }), [timeZone]);
  return (
    <RegionalProvider settings={settings}>
      <Panel {...rest} />
    </RegionalProvider>
  );
}
