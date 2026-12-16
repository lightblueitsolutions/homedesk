import "server-only";
import { userClient } from "@/core/auth/supabase";
import { activityArgs, type ActivityFilterValues, type AiActivityRow } from "../lib/view";
import type { AiConnectionRow } from "../lib/view";

/** Reads for the AI Assistant screens (standard 6.1 §22). The database checks every permission. */

export interface MyAiState {
  user_name: string;
  username: string;
  role_name: string;
  company: string;
  /** The company's plan includes AI Assistant (§22.4). */
  plan_ok: boolean;
  role_ok: boolean;
  user_on: boolean;
  refusal: string | null;
  connections: AiConnectionRow[];
}

export interface AiSettings {
  plan_ok: boolean;
  connections: AiConnectionRow[];
}

export async function myAiState(): Promise<MyAiState | null> {
  const { data, error } = await (await userClient()).rpc("my_ai_state");
  return error ? null : ((data ?? null) as MyAiState | null);
}

export async function aiAssistantSettings(): Promise<AiSettings | null> {
  const { data, error } = await (await userClient()).rpc("ai_assistant_settings");
  return error ? null : ((data ?? null) as AiSettings | null);
}

export async function aiActivity(
  all: boolean,
  f: ActivityFilterValues,
  limit = 200,
): Promise<AiActivityRow[] | null> {
  const { data, error } = await (
    await userClient()
  ).rpc("ai_activity", activityArgs(all, f, limit));
  return error ? null : ((data ?? []) as AiActivityRow[]);
}

/** The company's time zone, for dates on these screens. */
export async function companyTimeZone(): Promise<string> {
  const { data } = await (
    await userClient()
  )
    .from("tenant_settings")
    .select("time_zone")
    .maybeSingle();
  return (data?.time_zone as string | undefined) ?? "Asia/Kolkata";
}
