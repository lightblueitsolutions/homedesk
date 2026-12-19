"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton } from "@/core/ui";
import { t } from "@/core/i18n";
import { canFinish, SETUP_STEPS, type SetupState } from "../model";
import "./setup.css";

type Mark = (
  step: string | null,
  action: "done" | "skip" | "finish",
) => Promise<{ ok: boolean; error?: string }>;

/** The setup wizard: each step opens the screen where it is done, then is marked done or skipped. */
export function SetupWizard({ state, mark }: { state: SetupState; mark: WithKey<Mark> }) {
  const router = useRouter();
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function act(step: string | null, action: "done" | "skip" | "finish") {
    setBusy(step ?? "finish");
    setError(null);
    const res = await keyed(mark)(step, action);
    setBusy(null);
    if (!res.ok) return setError(t(`setup.errors.${res.error ?? "unavailable"}`));
    if (action === "finish") router.push("/");
    else router.refresh();
  }

  return (
    <div className="setup">
      <ol className="setup__steps">
        {SETUP_STEPS.map((s, i) => {
          const done = state.done.includes(s.key);
          const skipped = state.skipped.includes(s.key);
          return (
            <li key={s.key} className={`setup__step${done ? " setup__step--done" : ""}`}>
              <div className="setup__head">
                <span className="setup__num" aria-hidden="true">
                  {i + 1}
                </span>
                <div>
                  <h2 className="setup__title">{t(`setup.steps.${s.key}.title`)}</h2>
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
              <div className="setup__actions">
                <a className="setup__open" href={`${s.path}?from=setup`}>
                  {t("setup.open")}
                </a>
                <ActionButton
                  busyLabel={t("core.feel.working")}
                  doneLabel={false}
                  type="button"
                  size="sm"
                  variant={done ? "secondary" : "primary"}
                  disabled={busy !== null}
                  onAction={() => act(s.key, "done")}
                >
                  {t("setup.markDone")}
                </ActionButton>
                {s.required ? null : (
                  <ActionButton
                    busyLabel={t("core.feel.working")}
                    doneLabel={false}
                    type="button"
                    size="sm"
                    variant="ghost"
                    disabled={busy !== null}
                    onAction={() => act(s.key, "skip")}
                  >
                    {t("setup.skip")}
                  </ActionButton>
                )}
              </div>
            </li>
          );
        })}
        <li className="setup__step">
          <div className="setup__head">
            <span className="setup__num" aria-hidden="true">
              {SETUP_STEPS.length + 1}
            </span>
            <div>
              <h2 className="setup__title">{t("setup.steps.summary.title")}</h2>
              <p className="setup__hint">
                {t("setup.summary", {
                  done: state.done.length,
                  skipped: state.skipped.length,
                  total: SETUP_STEPS.length,
                })}
              </p>
            </div>
          </div>
          <div className="setup__actions">
            <ActionButton
              doneLabel={false}
              type="button"
              variant="primary"
              disabled={busy !== null || !canFinish(state)}
              onAction={() => act(null, "finish")}
            >
              {t("setup.finish")}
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
