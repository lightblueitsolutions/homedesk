import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { wordVars, type CompanyWords } from "@/core/i18n";
import { fillTemplate } from "@/core/notifications/catalogue";
import type { Formats } from "@/core/regional/bound";
import { bellText } from "../bell-text";
import { PUSH_EVENTS } from "../model";

/**
 * A company's own in-app texts (standard 6.1 §11.4; DL-3525) and its per-event push switches
 * (§11.3; DL-3522). The bell asks every 20 seconds, so each server keeps them for one minute per
 * company: a saved change shows within a minute.
 */
export interface CompanyAlertSettings {
  texts: Map<string, string>;
  /** Events whose push is on for the company (defaults, then the company's switches). */
  pushEvents: Set<string>;
}

const TTL_MS = 60_000;
const cache = new Map<string, { at: number; value: CompanyAlertSettings }>();

export async function loadCompanyAlerts(
  db: SupabaseClient,
  tenantId: string,
  now = Date.now(),
): Promise<CompanyAlertSettings> {
  const hit = cache.get(tenantId);
  if (hit && now - hit.at < TTL_MS) return hit.value;
  const [texts, rules] = await Promise.all([
    db
      .from("notification_templates")
      .select("event_key, body")
      .eq("tenant_id", tenantId)
      .eq("channel", "in_app")
      .not("body", "is", null),
    db
      .from("notification_rules")
      .select("event_key, is_on")
      .eq("tenant_id", tenantId)
      .eq("channel", "push"),
  ]);
  const value = settingsFrom(
    (texts.data ?? []) as { event_key: string; body: string }[],
    (rules.data ?? []) as { event_key: string; is_on: boolean }[],
  );
  // A failed read shows the defaults this time and asks again next time.
  if (!texts.error && !rules.error) cache.set(tenantId, { at: now, value });
  return value;
}

export function settingsFrom(
  texts: { event_key: string; body: string }[],
  rules: { event_key: string; is_on: boolean }[],
): CompanyAlertSettings {
  const pushEvents = new Set<string>(PUSH_EVENTS);
  for (const r of rules) {
    if (r.is_on) pushEvents.add(r.event_key);
    else pushEvents.delete(r.event_key);
  }
  return { texts: new Map(texts.map((r) => [r.event_key, r.body])), pushEvents };
}

/** Forget a company's settings on this server (after a save here). */
export function forgetCompanyAlerts(tenantId: string): void {
  cache.delete(tenantId);
}

/** The values an alert's text may use: its own, a length in the company's format, and its words. */
export function alertValues(
  item: { event_key: string; params: Record<string, unknown> | null },
  formats: Pick<Formats, "duration" | "money" | "day">,
  words: CompanyWords,
): Record<string, string> {
  const { vars } = bellText({ event_key: item.event_key, params: item.params ?? {} }, formats);
  return { ...wordVars(words), ...vars };
}

/** The company's text for one alert with its values filled in, or null for the default text. */
export function companyText(
  texts: ReadonlyMap<string, string>,
  item: { event_key: string; params: Record<string, unknown> | null },
  formats: Pick<Formats, "duration" | "money" | "day">,
  words: CompanyWords,
): string | null {
  const body = texts.get(item.event_key);
  return body ? fillTemplate(body, alertValues(item, formats, words)) : null;
}
