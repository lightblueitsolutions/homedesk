"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { keyed, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";
import { ActionButton } from "@/core/ui";
import { t } from "@/core/i18n";
import { SETUP_STEPS, stepOfPath, type Mark, type SetupState } from "../model";
import "./setup.css";

/**
 * The bar above the screen of a set-up step (Phase 4 section 5, DL-6423): which step this is, and one
 * press that marks it and goes back to the list. Opening the screen is written down, so a step cannot
 * be marked done unseen. Any other screen only gets the way back. Shown while the set-up is not finished,
 * or while the Super Admin shows the steps again.
 */
export function SetupBar({ state, mark }: { state: SetupState; mark: WithKey<Mark> }) {
  const router = useRouter();
  const path = usePathname() ?? "/";
  const step = stepOfPath(path);
  const key = step?.key ?? null;
  const opened = useRef<{ key: string; saved: Promise<{ ok: boolean } | undefined> } | null>(null);
  const [problem, setProblem] = useState<{ key: string; text: string } | null>(null);
  const isDone = key !== null && state.done.includes(key);

  useEffect(() => {
    if (!key || isDone || opened.current?.key === key) return;
    opened.current = {
      key,
      saved: keyed(mark, "SetupBar.mark")(key, "open").catch(() => undefined),
    };
  }, [key, isDone, mark]);

  const back = (
    <Link className="hd-btn hd-btn--secondary hd-btn--sm hd-focusable" href="/setup">
      {t("setup.bar.back")}
    </Link>
  );
  if (path === "/setup") return null;
  // A company at work that shows the steps again is not reminded on its other screens (DL-5867).
  if (!step && state.finished) return null;
  if (!step)
    return (
      <section className="setup-bar" aria-label={t("setup.title")}>
        <p className="setup-bar__what">{t("setup.bar.unfinished")}</p>
        <div className="setup__actions">{back}</div>
      </section>
    );

  const go = async (action: "done" | "skip") => {
    setProblem(null);
    // Opening the step may have got no answer: it is sent again first, or the step stays refused.
    if (!(await opened.current?.saved)?.ok)
      await keyedAnswer(mark, "SetupBar.mark")(step.key, "open");
    const res = await keyedAnswer(mark, "SetupBar.mark")(step.key, action);
    if (!res.ok)
      return setProblem({ key: step.key, text: t(`setup.errors.${res.error ?? "unavailable"}`) });
    router.push("/setup");
    router.refresh();
  };

  return (
    <section className="setup-bar" aria-label={t("setup.title")}>
      <p className="setup-bar__what">
        <strong>
          {t("setup.bar.step", {
            n: SETUP_STEPS.findIndex((s) => s.key === step.key) + 1,
            total: SETUP_STEPS.length,
            title: t(`setup.steps.${step.key}.title`),
          })}
        </strong>{" "}
        {t(isDone ? "setup.bar.isDone" : `setup.steps.${step.key}.hint`)}
      </p>
      <div className="setup__actions">
        {back}
        {isDone || step.required ? null : (
          <ActionButton
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            size="sm"
            variant="ghost"
            onAction={() => go("skip")}
          >
            {t("setup.skip")}
          </ActionButton>
        )}
        {isDone ? null : (
          <ActionButton
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            size="sm"
            variant="primary"
            onAction={() => go("done")}
          >
            {t("setup.bar.done")}
          </ActionButton>
        )}
      </div>
      {problem?.key === step.key ? (
        <p className="setup__error" role="alert">
          {problem.text}
        </p>
      ) : null}
    </section>
  );
}
