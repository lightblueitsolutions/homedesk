"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Button, Input, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyed } from "@/core/idempotency/keyed";
import { TERM_DEFAULTS, TERM_ROWS, termProblems, type TermWords } from "../terminology";
import type { TerminologyResult } from "../server/terminology";
import "./terminology.css";

/**
 * Terminology (standard 6.1 §8.7, DL-3321): one screen with every word a company may rename. Each
 * row shows the key, the default, the company's word (one and, where it has one, many) and Reset
 * to default. Everyone who may open Settings sees it; only the Super Admin changes it.
 */
export function TerminologyScreen({
  initial,
  canEdit,
  save,
}: {
  initial: TermWords;
  canEdit: boolean;
  save: (input: TermWords, requestKey: string) => Promise<TerminologyResult>;
}) {
  const router = useRouter();
  const [words, setWords] = useState<TermWords>(initial);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ tone: "ok" | "error"; text: string } | null>(null);
  const bad = new Set(termProblems(words));

  const set = (k: keyof TermWords, v: string) => {
    setWords((w) => ({ ...w, [k]: v }));
    setMessage(null);
  };

  const submit = async () => {
    if (bad.size > 0) {
      setMessage({ tone: "error", text: t("settings.terminology.errors.fix") });
      return;
    }
    setBusy(true);
    setMessage(null);
    const r = await keyed(save)(words);
    setBusy(false);
    if (!r.ok) {
      setMessage({ tone: "error", text: t(`settings.terminology.errors.${r.error}`) });
      return;
    }
    setMessage({ tone: "ok", text: t("settings.terminology.saved") });
    // New words redraw every screen under them (CompanyWordsProvider).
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
      {message ? (
        <p
          className={message.tone === "ok" ? "term-msg term-msg--ok" : "term-msg term-msg--error"}
          role={message.tone === "ok" ? "status" : "alert"}
        >
          {message.text}
        </p>
      ) : null}
      {canEdit ? (
        <div className="term-actions">
          <Button variant="primary" disabled={busy} onClick={submit}>
            {busy ? t("settings.terminology.saving") : t("settings.terminology.save")}
          </Button>
        </div>
      ) : null}
    </div>
  );
}
