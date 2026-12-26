"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { Button, Input, PageHeader, SavedSignal, SectionSave } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyedAnswer } from "@/core/idempotency/keyed";
import { TERM_DEFAULTS, TERM_KEYS, TERM_ROWS, termProblems, type TermWords } from "../terminology";
import type { TerminologyResult } from "../server/terminology";
import "./terminology.css";

const HERE = "/settings/terminology";

/**
 * Terminology (standard 6.1 §8.7, DL-3321): one screen with every word a company may rename. Each
 * row shows the key, the default, the company's word (one and, where it has one, many) and Reset
 * to default. Everyone who may open Settings sees it; only the Super Admin changes it.
 */
export function TerminologyScreen({
  initial,
  canEdit,
  save,
  justSaved = false,
}: {
  initial: TermWords;
  canEdit: boolean;
  save: (input: TermWords, requestKey: string) => Promise<TerminologyResult>;
  /** True right after a save: new words redraw the whole screen, so the address carries the news. */
  justSaved?: boolean;
}) {
  const router = useRouter();
  const [words, setWords] = useState<TermWords>(initial);
  const [busy, setBusy] = useState(false);
  const [kept, setKept] = useState<TermWords>(initial);
  const [saved, setSaved] = useState(false);
  const [news, setNews] = useState(justSaved);
  const [refusal, setRefusal] = useState<string | null>(null);
  const dirty = TERM_KEYS.some((k) => words[k] !== kept[k]);
  const bad = new Set(termProblems(words));
  // Shown once: then the address is tidied, so a reload does not say it again.
  useEffect(() => {
    if (justSaved) router.replace(HERE, { scroll: false });
  }, [justSaved, router]);

  const set = (k: keyof TermWords, v: string) => {
    setWords((w) => ({ ...w, [k]: v }));
    setRefusal(null);
    setSaved(false);
    setNews(false);
  };

  const submit = async () => {
    if (bad.size > 0) {
      setRefusal(t("settings.terminology.errors.fix"));
      return;
    }
    setBusy(true);
    setRefusal(null);
    const r = await keyedAnswer(save, "TerminologyScreen.save")(words);
    setBusy(false);
    if (!r.ok) {
      setRefusal(t(`settings.terminology.errors.${r.error}`));
      return;
    }
    setKept(words);
    setSaved(true);
    // New words redraw every screen under them (CompanyWordsProvider), this one too.
    router.replace(`${HERE}?saved=1`, { scroll: false });
    router.refresh();
  };

  return (
    <div className="app-stack">
      <PageHeader title={t("settings.screens6.names.settings-terminology")} />
      <p className="term-intro">{t("settings.terminology.intro")}</p>
      {canEdit ? null : <p className="term-note">{t("settings.terminology.readOnly")}</p>}
      <div className="term-table" role="table" aria-label={t("settings.terminology.tableLabel")}>
        <div className="term-row term-row--head" role="row">
          <span role="columnheader">{t("settings.terminology.cols.word")}</span>
          <span role="columnheader">{t("settings.terminology.cols.default")}</span>
          <span role="columnheader">{t("settings.terminology.cols.one")}</span>
          <span role="columnheader">{t("settings.terminology.cols.many")}</span>
          <span role="columnheader" className="term-sr">
            {t("settings.terminology.cols.reset")}
          </span>
        </div>
        {TERM_ROWS.map((row) => {
          const name = t(`settings.terminology.rows.${row.id}`);
          const def = row.many
            ? `${TERM_DEFAULTS[row.one]} / ${TERM_DEFAULTS[row.many]}`
            : TERM_DEFAULTS[row.one];
          const isDefault =
            words[row.one] === TERM_DEFAULTS[row.one] &&
            (!row.many || words[row.many] === TERM_DEFAULTS[row.many]);
          return (
            <div className="term-row" role="row" key={row.id}>
              <span role="cell" className="term-name">
                {name}
                <span className="term-hint">{t(`settings.terminology.hints.${row.id}`)}</span>
              </span>
              <span role="cell" className="term-default">
                <span className="term-label">{t("settings.terminology.cols.default")}</span>
                {def}
              </span>
              <span role="cell" className="term-field">
                <label className="term-label" htmlFor={`term-${row.one}`}>
                  {t("settings.terminology.cols.one")}
                </label>
                <Input
                  id={`term-${row.one}`}
                  value={words[row.one]}
                  maxLength={40}
                  disabled={!canEdit || busy}
                  aria-invalid={bad.has(row.one) || undefined}
                  aria-label={`${name}: ${t("settings.terminology.cols.one")}`}
                  onChange={(e) => set(row.one, e.target.value)}
                />
              </span>
              <span role="cell" className="term-field">
                {row.many ? (
                  <>
                    <label className="term-label" htmlFor={`term-${row.many}`}>
                      {t("settings.terminology.cols.many")}
                    </label>
                    <Input
                      id={`term-${row.many}`}
                      value={words[row.many]}
                      maxLength={40}
                      disabled={!canEdit || busy}
                      aria-invalid={bad.has(row.many) || undefined}
                      aria-label={`${name}: ${t("settings.terminology.cols.many")}`}
                      onChange={(e) => set(row.many!, e.target.value)}
                    />
                  </>
                ) : (
                  <span className="term-none">{t("settings.terminology.noMany")}</span>
                )}
              </span>
              <span role="cell" className="term-reset">
                {canEdit ? (
                  <Button
                    variant="ghost"
                    disabled={busy || isDefault}
                    title={t("settings.terminology.resetOne", { word: name })}
                    onClick={() => {
                      set(row.one, TERM_DEFAULTS[row.one]);
                      if (row.many) set(row.many, TERM_DEFAULTS[row.many]);
                    }}
                  >
                    {t("settings.terminology.reset")}
                  </Button>
                ) : null}
              </span>
            </div>
          );
        })}
      </div>
      <SavedSignal show={news} />
      {canEdit ? (
        <SectionSave
          label={t("settings.terminology.save")}
          onSave={() => void submit()}
          busy={busy}
          saved={saved}
          dirty={dirty}
          errors={
            refusal ? (
              <p className="term-refusal" role="alert">
                {refusal}
              </p>
            ) : null
          }
        />
      ) : null}
    </div>
  );
}
