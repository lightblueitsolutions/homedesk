"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useRef, useState } from "react";
import { ActionButton, Button } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  parsePins,
  PINCODE_LIMIT,
  type FieldExtrasErrorKey,
  type FieldExtrasResult,
} from "../model";
import "./field-extras.css";

export type SavePincodes = (input: {
  branchId: string;
  pins: string[];
}) => Promise<FieldExtrasResult<{ added: number; removed: number; total: number }>>;

/**
 * The pin codes one branch serves (Phase 3 section 12), on the branch detail page. Typed, pasted or
 * read from a CSV file; saved as one list. An empty list means no area check. The Owner and the
 * branch's manager edit; the page shows it only to them and the database checks again.
 */
export function PincodePanel({
  branchId,
  initial,
  save,
}: {
  branchId: string;
  initial: string[];
  save: WithKey<SavePincodes>;
}) {
  const router = useRouter();
  const file = useRef<HTMLInputElement>(null);
  const [pins, setPins] = useState<string[]>(initial);
  const [typed, setTyped] = useState("");
  const [bad, setBad] = useState<string[]>([]);
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<FieldExtrasErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [baseline, setBaseline] = useState<string[]>(initial);
  const dirty = pins.length !== baseline.length || pins.some((p, i) => p !== baseline[i]);

  const addFrom = (text: string) => {
    const r = parsePins(text);
    setBad(r.bad);
    setSaved(false);
    setPins((cur) => [...cur, ...r.pins.filter((p) => !cur.includes(p))].sort());
  };

  const onFile = async (f: File | undefined) => {
    if (file.current) file.current.value = "";
    if (!f || f.size > 200_000) return;
    addFrom(await f.text());
  };

  const submit = async () => {
    setBusy(true);
    setErrors([]);
    setSaved(false);
    const r = await keyed(save)({ branchId, pins }).catch(() => ({
      ok: false as const,
      errors: ["failed" as const],
    }));
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setBaseline(pins);
    setSaved(true);
    router.refresh();
  };

  return (
    <section className="fx-panel" aria-labelledby="fx-pins-title" data-testid="pincode-panel">
      <h2 id="fx-pins-title" className="fx-title">
        {t("fieldExtras.pincodes.title")}
      </h2>
      <p className="fx-muted">{t("fieldExtras.pincodes.hint")}</p>

      {pins.length ? (
        <>
          <p className="fx-muted" aria-live="polite">
            {t("fieldExtras.pincodes.count", { n: pins.length })}
          </p>
          <ul className="fx-chips" aria-label={t("fieldExtras.pincodes.listLabel")}>
            {pins.map((p) => (
              <li key={p} className="fx-chip">
                <span>{p}</span>
                <button
                  type="button"
                  aria-label={t("fieldExtras.pincodes.removeLabel", { pin: p })}
                  onClick={() => {
                    setSaved(false);
                    setPins((cur) => cur.filter((x) => x !== p));
                  }}
                >
                  {t("fieldExtras.pincodes.removeMark")}
                </button>
              </li>
            ))}
          </ul>
        </>
      ) : (
        <p className="fx-muted">{t("fieldExtras.pincodes.none")}</p>
      )}

      <Field label={t("fieldExtras.pincodes.add")} hint={t("fieldExtras.pincodes.addHint")}>
        <textarea
          className="fx-textarea"
          value={typed}
          rows={3}
          onChange={(e) => setTyped(e.target.value)}
        />
      </Field>
      <div className="fx-row">
        <Button
          variant="secondary"
          disabled={busy || !typed.trim()}
          onClick={() => {
            addFrom(typed);
            setTyped("");
          }}
        >
          {t("fieldExtras.pincodes.addButton")}
        </Button>
        <Button variant="ghost" disabled={busy} onClick={() => file.current?.click()}>
          {t("fieldExtras.pincodes.csv")}
        </Button>
        <input
          ref={file}
          type="file"
          accept=".csv,text/csv,text/plain"
          hidden
          aria-label={t("fieldExtras.pincodes.csvHint")}
          onChange={(e) => void onFile(e.target.files?.[0])}
        />
        {pins.length ? (
          <Button
            variant="ghost"
            disabled={busy}
            onClick={() => {
              setSaved(false);
              setPins([]);
            }}
          >
            {t("fieldExtras.pincodes.clear")}
          </Button>
        ) : null}
      </div>
      {bad.length ? (
        <p className="fx-needed" role="status">
          {t("fieldExtras.pincodes.badEntries", { list: bad.slice(0, 10).join(", ") })}
        </p>
      ) : null}
      {pins.length > PINCODE_LIMIT ? (
        <p className="fx-needed" role="alert">
          {t("fieldExtras.pincodes.tooMany", { n: PINCODE_LIMIT })}
        </p>
      ) : null}
      {errors.length ? (
        <div className="fx-errors" role="alert">
          {errors.map((e) => (
            <p key={e}>{t(`fieldExtras.errors.${e}`)}</p>
          ))}
        </div>
      ) : null}
      <div className="fx-row">
        <ActionButton
          doneLabel={false}
          variant="primary"
          disabled={busy || !dirty || pins.length > PINCODE_LIMIT}
          onAction={() => submit()}
        >
          {t("fieldExtras.pincodes.save")}
        </ActionButton>
        {dirty ? <span className="fx-muted">{t("fieldExtras.pincodes.unsaved")}</span> : null}
        {saved && !dirty ? (
          <span className="fx-ok" role="status">
            {t("fieldExtras.pincodes.saved")}
          </span>
        ) : null}
      </div>
    </section>
  );
}
