"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import { keyedDoor, partKey } from "@/core/idempotency/server";
import { createEntry } from "@/app/(staff)/jobs/actions";
import { createPlan } from "@/modules/recurring/server/actions";
import type { ListPlaceValue } from "@/modules/recurring/ui/list-place";
import {
  ACTIONS,
  DECLINED_REASONS,
  MOMENTS,
  isDay,
  isUuid,
  nextStepErrors,
  type About,
  type AnswerInput,
  type DeclinedList,
  type NextStepResult,
  type RuleInput,
} from "../model";
import { loadDeclined } from "./data";

// Server actions of the next-step helper. Each checks who is signed in and the shape of what the
// screen sent; every save goes through ONE server-only database call (next_step_action) that acts
// as the person's live session and checks every right and rule again.

const invalid: NextStepResult = { ok: false, errors: ["value_invalid"] };

async function door(
  action: string,
  args: Record<string, unknown>,
  requestKey: string,
  ownerOnly = false,
): Promise<NextStepResult> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  if (ownerOnly && !me.isOwner) return { ok: false, errors: ["not_allowed"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { error } = await keyedDoor(
    "next_step_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey,
  );
  return error ? { ok: false, errors: nextStepErrors(error) } : { ok: true };
}

const aboutArgs = (a: About): Record<string, string> | null => {
  if (!a || typeof a !== "object") return null;
  if ("jobId" in a) return isUuid(a.jobId) ? { job_id: a.jobId } : null;
  return isUuid(a.planId) ? { plan_id: a.planId } : null;
};
const text = (v: unknown, max: number): v is string => typeof v === "string" && v.length <= max;
const dayOrEmpty = (v: unknown) => v === "" || isDay(v);

export async function answerStep(
  about: About,
  ruleId: string,
  i: AnswerInput,
  requestKey: string,
): Promise<NextStepResult> {
  const source = aboutArgs(about);
  if (!source || !isUuid(ruleId) || !i || typeof i !== "object") return invalid;
  if (!["done", "not_now", "customer_declined"].includes(i.answer)) return invalid;
  if (i.declinedReason !== null && !DECLINED_REASONS.includes(i.declinedReason)) return invalid;
  if (!text(i.reasonText, 300)) return invalid;
  if (!dayOrEmpty(i.callBackOn) || !dayOrEmpty(i.callOn))
    return { ok: false, errors: ["day_invalid"] };
  return door(
    "answer",
    {
      ...source,
      rule_id: ruleId,
      answer: i.answer,
      declined_reason: i.declinedReason,
      reason_text: i.reasonText,
      call_back_on: i.callBackOn || null,
      call_on: i.callOn || null,
    },
    requestKey,
  );
}

// -------------------------------------------------------------- done by the form that was suggested
// The form saves first. Writing "done" beside it must never turn a saved order into an error: when
// it does not arrive, the suggestion simply waits on the order to be answered by hand.

export async function createPlanForStep(
  step: { ruleId: string; about: About },
  ...[customerId, input, requestKey]: Parameters<typeof createPlan>
): ReturnType<typeof createPlan> {
  const r = await createPlan(customerId, input, requestKey);
  const source = aboutArgs(step?.about);
  if (r.ok && source && isUuid(step.ruleId))
    await door(
      "answer",
      { ...source, rule_id: step.ruleId, answer: "done", made_plan_id: r.data.plan_id },
      partKey(requestKey, "next-step"),
    ).catch(() => undefined);
  return r;
}

export async function createEntryForStep(
  step: { ruleId: string; about: About },
  ...[input, requestKey]: Parameters<typeof createEntry>
): ReturnType<typeof createEntry> {
  const r = await createEntry(input, requestKey);
  const source = aboutArgs(step?.about);
  if (r.ok && source && isUuid(step.ruleId))
    await door(
      "answer",
      {
        ...source,
        rule_id: step.ruleId,
        answer: "done",
        // The database finds the one that was suggested: this customer, that workspace.
        made_job_ids: r.data.jobs.map((j) => j.id),
      },
      partKey(requestKey, "next-step"),
    ).catch(() => undefined);
  return r;
}

// ------------------------------------------------------------------------------ the Owner's rules

export async function saveRule(i: RuleInput, requestKey: string): Promise<NextStepResult> {
  if (!i || typeof i !== "object") return invalid;
  if (i.id !== null && !isUuid(i.id)) return { ok: false, errors: ["rule_not_found"] };
  if (!text(i.name, 80)) return { ok: false, errors: ["name_invalid"] };
  if (!text(i.text, 300)) return { ok: false, errors: ["text_invalid"] };
  if (!isUuid(i.workspaceId)) return { ok: false, errors: ["workspace_invalid"] };
  if (!MOMENTS.includes(i.shownAfter) || !ACTIONS.includes(i.action)) return invalid;
  if (typeof i.onlyWithoutPlan !== "boolean" || typeof i.active !== "boolean") return invalid;
  return door(
    "save_rule",
    {
      id: i.id,
      workspace_id: i.workspaceId,
      name: i.name,
      shown_after: i.shownAfter,
      suggestion_text: i.text,
      action: i.action,
      action_workspace_id: isUuid(i.actionWorkspaceId) ? i.actionWorkspaceId : null,
      action_template_id: isUuid(i.actionTemplateId) ? i.actionTemplateId : null,
      only_without_plan: i.onlyWithoutPlan,
      is_active: i.active,
    },
    requestKey,
    true,
  );
}

export async function saveMustAnswer(
  workspaceId: string,
  on: boolean,
  requestKey: string,
): Promise<NextStepResult> {
  if (!isUuid(workspaceId) || typeof on !== "boolean") return invalid;
  return door("save_compulsory", { workspace_id: workspaceId, on }, requestKey, true);
}

/** Another page of the customers who said no when asked. */
export async function refreshDeclined(
  place: ListPlaceValue,
  page: number,
): Promise<DeclinedList | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  return loadDeclined(await userClient(), {
    branchId: isUuid(place?.branchId) ? place.branchId : "",
    workspaceId: isUuid(place?.workspaceId) ? place.workspaceId : "",
    search: text(place?.search, 80) ? place.search : "",
    page: Number.isInteger(page) && page > 0 ? page : 1,
  });
}
