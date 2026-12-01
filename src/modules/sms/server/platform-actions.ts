"use server";

import { headers } from "next/headers";
import { getAccess, isSuperAdmin } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { isUuid } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import {
  isNote,
  isSmsEvent,
  parseCredits,
  smsErrorKeys,
  templateProblems,
  type SmsResult,
} from "../model";

// Server actions for the super admin's SMS screens (Phase 3 section 3.2: credits are added by the
// super admin only). Same design as the other doors: each checks who is signed in and the shape of
// what the screen sent, then ONE server-only database call (platform_sms_action) acts as the super
// admin's live session with the visitor address verified from the hosting platform's own headers.
// The database checks again that the session is a super admin's, and every rule.

const invalid = <T>(): SmsResult<T> => ({ ok: false, errors: ["value_invalid"] });

async function call<T>(action: string, args: Record<string, unknown>): Promise<SmsResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "platform") return { ok: false, errors: ["not_signed_in"] };
  // Support is view only (Phase 4 section 3.1): refused here, and again in the database.
  if (!isSuperAdmin(me)) return { ok: false, errors: ["not_allowed"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await serverKeyClient().rpc("platform_sms_action", {
    p_session_id: sessionId,
    p_ip: visitorIp(await headers()),
    p_action: action,
    p_args: args,
  });
  if (error) return { ok: false, errors: smsErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}

export interface TopUpInput {
  tenantId: string;
  credits: string | number;
  note: string;
  /** Made once when the form opens, so a double click adds the credits once. */
  requestKey: string;
}

export async function topUpCredits(
  input: TopUpInput,
): Promise<SmsResult<{ entry_id: string; balance: number }>> {
  if (!input || !isUuid(input.tenantId) || !isUuid(input.requestKey)) return invalid();
  const credits = parseCredits(input.credits);
  if (credits === null) return { ok: false, errors: ["credits_invalid"] };
  if (!isNote(input.note)) return { ok: false, errors: ["note_required"] };
  return call("top_up", {
    tenant_id: input.tenantId,
    credits,
    note: input.note.trim(),
    request_key: input.requestKey,
  });
}

export interface CorrectInput extends TopUpInput {
  entryId: string;
  direction: "plus" | "minus";
}

export async function correctCredits(
  input: CorrectInput,
): Promise<SmsResult<{ entry_id: string; balance: number }>> {
  if (
    !input ||
    !isUuid(input.tenantId) ||
    !isUuid(input.requestKey) ||
    !isUuid(input.entryId) ||
    (input.direction !== "plus" && input.direction !== "minus")
  )
    return invalid();
  const credits = parseCredits(input.credits);
  if (credits === null) return { ok: false, errors: ["credits_invalid"] };
  if (!isNote(input.note)) return { ok: false, errors: ["note_required"] };
  return call("correct", {
    tenant_id: input.tenantId,
    entry_id: input.entryId,
    direction: input.direction,
    credits,
    note: input.note.trim(),
    request_key: input.requestKey,
  });
}

export interface TemplateInput {
  event: string;
  language: "en" | "ml";
  dltId: string;
  body: string;
}

export async function addTemplate(
  input: TemplateInput,
): Promise<SmsResult<{ template_id: string }>> {
  if (!input || (input.language !== "en" && input.language !== "ml")) return invalid();
  if (typeof input.dltId !== "string" || typeof input.body !== "string") return invalid();
  const problems = templateProblems(input);
  if (problems.length) return { ok: false, errors: problems };
  if (!isSmsEvent(input.event)) return invalid();
  return call("add_template", {
    event_key: input.event,
    language: input.language,
    dlt_template_id: input.dltId.trim(),
    body: input.body.trim(),
  });
}

export async function switchTemplate(input: {
  templateId: string;
  isActive: boolean;
}): Promise<SmsResult<{ template_id: string; is_active: boolean }>> {
  if (!input || !isUuid(input.templateId) || typeof input.isActive !== "boolean") return invalid();
  return call("switch_template", { template_id: input.templateId, is_active: input.isActive });
}
