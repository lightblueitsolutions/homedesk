"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Button, Dialog, Input, SavedSignal, Select } from "@/core/ui";
import { t, type CompanyWords } from "@/core/i18n";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import {
  BRANCH_CODE_FORMATS,
  BRANCH_WORD_CHOICES,
  HEAD_WORD_CHOICES,
  type AdminErrorKey,
  type AdminResult,
  type BranchCodeFormat,
} from "../../admin-model";
import type { BranchWordsInput } from "../../server/admin-actions";
import { Errors } from "./Errors";
import { Field } from "./Field";
import "./admin.css";

const CUSTOM = "custom";

/**
 * The company's word for a branch and for its head (standard 3.2, 3.3), and the branch ID format
 * (3.6). Owner only. The format locks once a branch exists: "Change format" renumbers every
 * branch in one step after a confirmation.
 */
export function BranchWordsPanel({
  initial,
  codeFormat,
  branchCount,
  saveWords,
  changeFormat,
  justSaved = false,
}: {
  initial: CompanyWords;
  codeFormat: BranchCodeFormat;
  branchCount: number;
  saveWords: WithKey<(input: BranchWordsInput) => Promise<AdminResult<{ ok: boolean }>>>;
  changeFormat: WithKey<
    (input: { format: BranchCodeFormat }) => Promise<AdminResult<{ changed: number }>>
  >;
  /** True right after the words were saved: new words redraw the whole screen, so the page says it. */
  justSaved?: boolean;
}) {
  const router = useRouter();
  const preset = BRANCH_WORD_CHOICES.find(
    (c) => c.singular === initial.branch && c.plural === initial.branches,
  );
  const [choice, setChoice] = useState<string>(preset ? preset.singular : CUSTOM);
  const [singular, setSingular] = useState(initial.branch);
  const [plural, setPlural] = useState(initial.branches);
  const headPreset = (HEAD_WORD_CHOICES as readonly string[]).includes(initial.head);
  const [headChoice, setHeadChoice] = useState<string>(headPreset ? initial.head : CUSTOM);
  const [head, setHead] = useState(initial.head);
  const [format, setFormat] = useState<BranchCodeFormat>(codeFormat);
  const [asking, setAsking] = useState(false);
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [note, setNote] = useState<string | null>(
    justSaved ? t("access.admin.branchWords.saved") : null,
  );
  const [busy, setBusy] = useState(false);
  // The saved note came through the address: show it once, then tidy the address so a reload
  // does not show it again.
  useEffect(() => {
    if (justSaved) router.replace("/settings/company", { scroll: false });
  }, [justSaved, router]);

  const submitWords = async () => {
    setBusy(true);
    setErrors([]);
    setNote(null);
    const r = await keyed(saveWords)({
      branchLabelSingular: singular,
      branchLabelPlural: plural,
      branchHeadLabel: head,
    });
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
    setNote(t("access.admin.branchWords.saved"));
    // New words redraw every screen under them (CompanyWordsProvider), which clears this note, so
    // the saved note travels in the address and the page shows it again.
    router.replace("/settings/company?saved=words", { scroll: false });
    router.refresh();
  };

  const submitFormat = async () => {
    setBusy(true);
    setErrors([]);
    setNote(null);
    const r = await keyed(changeFormat)({ format });
    setBusy(false);
    setAsking(false);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
    setNote(t("access.admin.branchWords.changed", { count: r.data.changed }));
    router.refresh();
  };

  const formatLabel = (f: BranchCodeFormat) => t(`access.admin.branchWords.format.${f}`);

  return (
    <section className="adm-panel" aria-labelledby="branch-words-title">
      <h2 className="adm-panel__title" id="branch-words-title">
        {t("access.admin.branchWords.title")}
      </h2>
      <p className="adm-muted">{t("access.admin.branchWords.hint")}</p>
      <div className="adm-grid">
        <Field
          label={t("access.admin.branchWords.word")}
          hint={t("access.admin.branchWords.brandNote")}
        >
          <Select
            value={choice}
            onChange={(e) => {
              const c = BRANCH_WORD_CHOICES.find((x) => x.singular === e.target.value);
              setChoice(e.target.value);
              if (c) {
                setSingular(c.singular);
                setPlural(c.plural);
              }
            }}
            options={[
              ...BRANCH_WORD_CHOICES.map((c) => ({ value: c.singular, label: c.singular })),
              { value: CUSTOM, label: t("access.admin.branchWords.custom") },
            ]}
          />
        </Field>
        {choice === CUSTOM ? (
          <>
            <Field label={t("access.admin.branchWords.singular")} required>
              <Input
                value={singular}
                maxLength={40}
                onChange={(e) => setSingular(e.target.value)}
              />
            </Field>
            <Field label={t("access.admin.branchWords.plural")} required>
              <Input value={plural} maxLength={40} onChange={(e) => setPlural(e.target.value)} />
            </Field>
          </>
        ) : null}
        <Field label={t("access.admin.branchWords.headWord")}>
          <Select
            value={headChoice}
            onChange={(e) => {
              setHeadChoice(e.target.value);
              if (e.target.value !== CUSTOM) setHead(e.target.value);
            }}
            options={[
              ...HEAD_WORD_CHOICES.map((h) => ({ value: h, label: h })),
              { value: CUSTOM, label: t("access.admin.branchWords.custom") },
            ]}
          />
        </Field>
        {headChoice === CUSTOM ? (
          <Field label={t("access.admin.branchWords.custom")} required>
            <Input value={head} maxLength={40} onChange={(e) => setHead(e.target.value)} />
          </Field>
        ) : null}
      </div>
      <div className="adm-buttons">
        <ActionButton
          doneLabel={false}
          variant="primary"
          type="button"
          disabled={busy}
          onAction={() => submitWords()}
        >
          {t("access.admin.branchWords.save")}
        </ActionButton>
      </div>

      <h3 className="adm-panel__title">{t("access.admin.branchWords.formatTitle")}</h3>
      <p className="adm-muted">
        {t("access.admin.branchWords.formatHint")}{" "}
        {branchCount > 0 ? t("access.admin.branchWords.formatLocked") : null}
      </p>
      <div className="adm-grid">
        <Field label={t("access.admin.branchWords.formatTitle")}>
          <Select
            value={format}
            onChange={(e) => setFormat(e.target.value as BranchCodeFormat)}
            options={BRANCH_CODE_FORMATS.map((f) => ({ value: f, label: formatLabel(f) }))}
          />
        </Field>
      </div>
      {format !== codeFormat ? (
        <div className="adm-buttons">
          <Button
            variant="secondary"
            type="button"
            disabled={busy}
            onClick={() => (branchCount > 0 ? setAsking(true) : void submitFormat())}
          >
            {t("access.admin.branchWords.change")}
          </Button>
        </div>
      ) : null}
      <Errors errors={errors} />
      {/* The green tick for saved words; the note stays, as it says when open screens change. */}
      <SavedSignal show={note === t("access.admin.branchWords.saved")} quiet />
      {note ? (
        <p className="adm-note" role="status">
          {note}
        </p>
      ) : null}
      <Dialog
        open={asking}
        title={t("access.admin.branchWords.confirmTitle")}
        description={t("access.admin.branchWords.confirmBody", {
          count: branchCount,
          format: formatLabel(format),
        })}
        onClose={() => setAsking(false)}
        footer={
          <div className="adm-buttons">
            <Button variant="secondary" type="button" onClick={() => setAsking(false)}>
              {t("access.admin.cancel")}
            </Button>
            <ActionButton
              doneLabel={false}
              variant="primary"
              type="button"
              disabled={busy}
              onAction={() => submitFormat()}
            >
              {t("access.admin.branchWords.confirm")}
            </ActionButton>
          </div>
        }
      />
    </section>
  );
}
