"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState, useSyncExternalStore } from "react";
import { ActionButton, Button, Card, Dialog, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import { Field } from "@/modules/customers/components/Field";
import type { MessagingResult } from "@/modules/messaging/model";
import type { PreparedMessage } from "@/modules/messaging/server/actions";
import {
  DECLINED_REASONS,
  aboutId,
  answerProblems,
  canRepair,
  stepHref,
  type About,
  type Answer,
  type AnswerInput,
  type DeclinedReason,
  type NextStep,
  type NextStepError,
  type NextStepResult,
  type NextSteps,
} from "../model";
import { NextStepErrors } from "./NextStepErrors";
import "@/modules/complaints/ui/complaints.css";
import "./next-steps.css";

export interface NextStepActions {
  answer: WithKey<(about: About, ruleId: string, input: AnswerInput) => Promise<NextStepResult>>;
  /** The ready message of an order; not there for an ended recurring order. */
  openMessage: WithKey<
    (input: { jobId: string; templateId: string }) => Promise<MessagingResult<PreparedMessage>>
  > | null;
}

// Suggestions this person has closed without an answer, for as long as the browser tab lives: they
// do not come up by themselves again, and wait as one line on the page.
const listeners = new Set<() => void>();
const storeKey = (id: string, rule: string) => `next-step:${id}:${rule}`;
const closedInMemory = new Set<string>();
function isClosed(key: string): boolean {
  if (closedInMemory.has(key)) return true;
  try {
    return window.sessionStorage.getItem(key) === "closed";
  } catch {
    return false;
  }
}
function setClosed(key: string) {
  try {
    window.sessionStorage.setItem(key, "closed");
  } catch {
    closedInMemory.add(key);
  }
  listeners.forEach((l) => l());
}
const listen = (l: () => void) => {
  listeners.add(l);
  return () => {
    listeners.delete(l);
  };
};
const listenOnline = (l: () => void) => {
  window.addEventListener("online", l);
  window.addEventListener("offline", l);
  return () => {
    window.removeEventListener("online", l);
    window.removeEventListener("offline", l);
  };
};

/**
 * What to suggest to the customer now (Phase 2 section 6): it comes up over the page by itself,
 * one suggestion at a time, and takes an answer. Each one waits as a line on the page until then.
 * Where the workspace asks for an answer the desk can't close it without one, except while the
 * network is away. A field person gets the text and the answers, never the forms of the office.
 */
export function NextStepPanel({
  about,
  data,
  variant = "desk",
  actions,
}: {
  about: About;
  data: NextSteps | null;
  variant?: "desk" | "phone";
  actions: NextStepActions;
}) {
  const [answered, setAnswered] = useState<readonly string[]>([]);
  // Opened by hand from its line on the page.
  const [asked, setAsked] = useState<string | null>(null);
  // Closed just now: a needed answer that could not be given does not come straight back.
  const [escaped, setEscaped] = useState<readonly string[]>([]);
  const router = useRouter();
  const left = (data?.steps ?? []).filter((s) => !answered.includes(s.rule_id));
  const keyOf = (s: NextStep) => storeKey(aboutId(about), s.rule_id);
  // Nothing comes up while the page is still being drawn by the server.
  const closed = useSyncExternalStore(
    listen,
    () =>
      left
        .filter((s) => isClosed(keyOf(s)))
        .map((s) => s.rule_id)
        .join(),
    () => "drawing",
  );
  if (!data || !left.length) return null;
  const comesUp = (s: NextStep) =>
    closed !== "drawing" &&
    !escaped.includes(s.rule_id) &&
    ((s.must_answer && variant === "desk") || !closed.includes(s.rule_id));
  const step = left.find((s) => s.rule_id === asked) ?? left.find(comesUp);
  // An answer can arrive late, when another suggestion is open already: that one stays.
  const leave = (s: NextStep) => setAsked((a) => (a === s.rule_id ? null : a));
  const total = data.steps.length;
  return (
    <>
      <Card title={t("nextSteps.panel.title")}>
        <div className="ns-lines">
          {left.map((s) => (
            <div key={s.rule_id} className="ns-line">
              <p className="cmp-text">{t("nextSteps.panel.waiting", { text: s.text })}</p>
              <Button
                variant="secondary"
                aria-label={
                  left.length > 1 ? t("nextSteps.panel.answerNamed", { text: s.text }) : undefined
                }
                onClick={() => setAsked(s.rule_id)}
              >
                {t("nextSteps.panel.answer")}
              </Button>
            </div>
          ))}
        </div>
      </Card>
      {step ? (
        <Suggestion
          key={step.rule_id}
          about={about}
          step={step}
          data={data}
          variant={variant}
          place={total > 1 ? { n: data.steps.indexOf(step) + 1, total } : null}
          actions={actions}
          onClose={() => {
            leave(step);
            setEscaped((e) => [...e, step.rule_id]);
            setClosed(keyOf(step));
          }}
          onAnswered={() => {
            leave(step);
            setAnswered((a) => [...a, step.rule_id]);
            router.refresh();
          }}
        />
      ) : null}
    </>
  );
}

/** After this long without an answer from HomeDesk the suggestion can be closed. */
const SLOW_MS = 8000;

const EMPTY: Omit<AnswerInput, "answer"> = {
  declinedReason: null,
  reasonText: "",
  callBackOn: "",
  callOn: "",
};

function Suggestion({
  about,
  step,
  data,
  variant,
  place,
  actions,
  onClose,
  onAnswered,
}: {
  about: About;
  step: NextStep;
  data: NextSteps;
  variant: "desk" | "phone";
  place: { n: number; total: number } | null;
  actions: NextStepActions;
  onClose: () => void;
  onAnswered: () => void;
}) {
  const [asking, setAsking] = useState<"no" | "call" | null>(null);
  const [input, setInput] = useState(EMPTY);
  const [errors, setErrors] = useState<NextStepError[]>([]);
  const [message, setMessage] = useState<PreparedMessage | null>(null);
  const [messageErrors, setMessageErrors] = useState<readonly string[]>([]);
  // The answer never arrived, takes long, or was refused for a reason this person can't put right:
  // nobody is held for that.
  const [lost, setLost] = useState(false);
  const online = useSyncExternalStore(
    listenOnline,
    () => window.navigator.onLine !== false,
    () => true,
  );
  const set = (patch: Partial<typeof EMPTY>) => setInput((i) => ({ ...i, ...patch }));

  // The forms of the office are for the desk; a field person may still write a call down.
  const acts =
    step.can_act &&
    (variant === "desk" || step.action === "none" || step.action === "add_follow_up_call");
  // At a door nobody is held, whatever they are in the office.
  const mustAnswer = variant === "desk" && step.must_answer && acts && online && !lost;
  const href = acts ? stepHref(step, about) : null;
  const jobId = "jobId" in about ? about.jobId : null;
  const { openMessage } = actions;

  const send = async (answer: Answer) => {
    const said: AnswerInput = { answer, ...input };
    const problems = answerProblems(said, step.action, data.today);
    setErrors(problems);
    if (problems.length) return;
    const slow = setTimeout(() => setLost(true), SLOW_MS);
    const r: NextStepResult = await keyed(actions.answer, "Suggestion.answer")(
      about,
      step.rule_id,
      said,
    )
      .catch((): NextStepResult => ({ ok: false, errors: ["failed"] }))
      .finally(() => clearTimeout(slow));
    if (r.ok) return onAnswered();
    if (!r.errors.every(canRepair)) setLost(true);
    setErrors(r.errors);
  };
  const prepare = async () => {
    if (!openMessage || !jobId || !step.template_id) return;
    setMessageErrors([]);
    const r = await keyed(
      openMessage,
      "Suggestion.openMessage",
    )({ jobId, templateId: step.template_id }).catch(
      () => ({ ok: false, errors: ["failed"] }) as const,
    );
    if (r.ok) setMessage(r.data);
    else setMessageErrors(r.errors);
  };
  const ask = (what: "no" | "call" | null) => {
    setErrors([]);
    setInput(EMPTY);
    setAsking(what);
  };

  const answerButton = (answer: Answer, label: string, variantName: "primary" | "secondary") => (
    <ActionButton variant={variantName} doneLabel={false} onAction={() => send(answer)}>
      {label}
    </ActionButton>
  );
  return (
    <Dialog
      open
      title={t("nextSteps.panel.title")}
      description={place ? t("nextSteps.panel.of", place) : undefined}
      onClose={mustAnswer ? undefined : onClose}
      footer={
        asking ? (
          <div className="cmp-actions">
            <Button variant="ghost" onClick={() => ask(null)}>
              {t("nextSteps.panel.back")}
            </Button>
            {answerButton(
              asking === "no" ? "customer_declined" : "done",
              t("nextSteps.panel.save"),
              "primary",
            )}
          </div>
        ) : mustAnswer ? (
          <p className="cmp-muted">{t("nextSteps.panel.needed")}</p>
        ) : (
          <Button variant="ghost" onClick={onClose}>
            {t(acts ? "nextSteps.panel.close" : "nextSteps.panel.leave")}
          </Button>
        )
      }
    >
      <div className="ns-box">
        <p className="ns-text">{step.text}</p>
        {asking === "no" ? (
          <>
            <Field label={t("nextSteps.panel.why")} required>
              <Select
                value={input.declinedReason ?? ""}
                onChange={(e) =>
                  set({ declinedReason: (e.target.value || null) as DeclinedReason | null })
                }
                options={[
                  { value: "", label: t("nextSteps.panel.choose") },
                  ...DECLINED_REASONS.map((r) => ({
                    value: r,
                    label: t(`recurring.declinedReason.${r}`),
                  })),
                ]}
              />
            </Field>
            <Field label={t("nextSteps.panel.words")} required={input.declinedReason === "other"}>
              <Input
                value={input.reasonText}
                maxLength={300}
                onChange={(e) => set({ reasonText: e.target.value })}
              />
            </Field>
            {step.can_call_back ? (
              <Field label={t("nextSteps.panel.callBack")} hint={t("nextSteps.panel.callBackHint")}>
                <Input
                  type="date"
                  value={input.callBackOn}
                  min={data.today}
                  onChange={(e) => set({ callBackOn: e.target.value })}
                />
              </Field>
            ) : null}
          </>
        ) : asking === "call" ? (
          <Field label={t("nextSteps.panel.callOn")} required>
            <Input
              type="date"
              value={input.callOn}
              min={data.today}
              onChange={(e) => set({ callOn: e.target.value })}
            />
          </Field>
        ) : (
          <div className="ns-answers">
            {message ? (
              <>
                <p className="cmp-muted">{t("nextSteps.panel.messageHint")}</p>
                <p className="ns-message">{message.text}</p>
                <a
                  className="cmp-button-link cmp-button-link--primary"
                  href={message.url}
                  target="_blank"
                  rel="noopener noreferrer"
                  onClick={() => void send("done")}
                >
                  {t("nextSteps.panel.openWhatsApp")}
                </a>
              </>
            ) : null}
            {href ? (
              <Link className="cmp-button-link cmp-button-link--primary" href={href}>
                {step.action === "new_first_entry"
                  ? t("nextSteps.panel.newOrder", { name: step.action_workspace_name ?? "" })
                  : t("nextSteps.panel.createPlan")}
              </Link>
            ) : null}
            {acts && step.action === "send_template" && openMessage && !message ? (
              <ActionButton
                variant="primary"
                busyLabel={t("core.feel.working")}
                doneLabel={false}
                onAction={prepare}
              >
                {t("nextSteps.panel.prepare")}
              </ActionButton>
            ) : null}
            {acts && step.action === "add_follow_up_call" ? (
              <Button variant="primary" onClick={() => ask("call")}>
                {t("nextSteps.panel.addCall")}
              </Button>
            ) : null}
            {acts && step.action !== "add_follow_up_call"
              ? answerButton(
                  "done",
                  t(
                    step.action === "none" ? "nextSteps.panel.done" : "nextSteps.panel.alreadyDone",
                  ),
                  step.action === "none" ? "primary" : "secondary",
                )
              : null}
            {acts ? answerButton("not_now", t("nextSteps.panel.notNow"), "secondary") : null}
            <Button variant="secondary" onClick={() => ask("no")}>
              {t("nextSteps.panel.declined")}
            </Button>
          </div>
        )}
        <NextStepErrors errors={errors} />
        {messageErrors.length ? (
          <div className="cmp-error" role="alert">
            {messageErrors.map((e) => (
              <p key={e}>{t(`messaging.errors.${e}`)}</p>
            ))}
          </div>
        ) : null}
      </div>
    </Dialog>
  );
}
