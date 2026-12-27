"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  canFinish,
  nextStep,
  SETUP_STEPS,
  type Mark,
  type SetupFact,
  type SetupState,
} from "../model";
import { startFresh } from "./start-fresh";
import "./setup.css";

/**
 * The set-up steps of a new company, one at a time and in order (Phase 4 section 5, DL-6423). A step
 * is marked done on its own screen (SetupBar), which leads back here. The last one shows what was set.
 */
export function SetupWizard({
  state,
  facts,
  mark,
}: {
  state: SetupState;
  facts: SetupFact[];
  mark: WithKey<Mark>;
}) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const next = nextStep(state);

  async function act(step: string | null, action: "skip" | "finish") {
    setBusy(true);
    setError(null);
    const res = await keyedAnswer(mark, "SetupWizard.mark")(step, action);
    setBusy(false);
    if (!res.ok) return setError(t(`setup.errors.${res.error ?? "unavailable"}`));
    if (action === "finish") startFresh();
    else router.refresh();
  }

  return (
    <div className="setup">
      <ol className="setup__steps">
        {SETUP_STEPS.map((s, i) => {
          const done = state.done.includes(s.key);
          const skipped = state.skipped.includes(s.key);
          const isNext = next?.key === s.key;
          const title = t(`setup.steps.${s.key}.title`);
          return (
            <li
              key={s.key}
              className={`setup__step${done ? " setup__step--done" : isNext ? " setup__step--next" : ""}`}
              aria-current={isNext ? "step" : undefined}
            >
              <div className="setup__head">
                <span className="setup__num" aria-hidden="true">
                  {i + 1}
                </span>
                <div>
                  <h2 className="setup__title">{title}</h2>
                  <p className="setup__hint">{t(`setup.steps.${s.key}.hint`)}</p>
                  <p className="setup__state">
                    {done
                      ? t("setup.state.done")
                      : skipped
                        ? t("setup.state.skipped")
                        : s.required
                          ? t("setup.state.required")
                          : t("setup.state.optional")}
                  </p>
                </div>
              </div>
              {done || skipped || isNext ? (
                <div className="setup__actions">
                  {isNext && !s.required ? (
                    <ActionButton
                      busyLabel={t("core.feel.working")}
                      doneLabel={false}
                      size="sm"
                      variant="ghost"
                      disabled={busy}
                      onAction={() => act(s.key, "skip")}
                    >
                      {t("setup.skip")}
                    </ActionButton>
                  ) : null}
                  <Link
                    className={`hd-btn hd-btn--sm hd-focusable ${isNext ? "hd-btn--primary" : "hd-btn--secondary"}`}
                    href={s.path}
                    aria-label={`${t(done ? "setup.change" : "setup.open")}: ${title}`}
                  >
                    {t(done ? "setup.change" : "setup.open")}
                  </Link>
                </div>
              ) : null}
            </li>
          );
        })}
        <li
          className={`setup__step${next ? "" : " setup__step--next"}`}
          aria-current={next ? undefined : "step"}
        >
          <section className="setup__summary" aria-label={t("setup.steps.summary.title")}>
            <h2 className="setup__title">{t("setup.steps.summary.title")}</h2>
            <p className="setup__hint">{t("setup.summary")}</p>
            <dl className="setup__facts">
              {SETUP_STEPS.filter(
                (s) => state.done.includes(s.key) || state.skipped.includes(s.key),
              ).map((s) => (
                <div key={s.key}>
                  <dt>{t(`setup.steps.${s.key}.title`)}</dt>
                  <dd>
                    {state.skipped.includes(s.key) ? (
                      <span>{t("setup.state.skipped")} </span>
                    ) : null}
                    <span>{facts.find((f) => f.step === s.key)?.text}</span>
                  </dd>
                </div>
              ))}
            </dl>
          </section>
          <div className="setup__actions">
            <ActionButton
              doneLabel={false}
              variant="primary"
              disabled={busy || !(state.finished || canFinish(state))}
              onAction={() => act(null, "finish")}
            >
              {t(state.finished ? "setup.putAway" : "setup.finish")}
            </ActionButton>
          </div>
        </li>
      </ol>
      {error ? (
        <p className="setup__error" role="alert">
          {error}
        </p>
      ) : null}
    </div>
  );
}
