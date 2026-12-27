import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { isEmailConfigured } from "@/core/auth/email";
import {
  NOTIFICATION_EVENTS,
  isAlwaysOn,
  isNewEvent,
  type Channel,
  type NotificationEvent,
} from "@/core/notifications/catalogue";
import { isSmsConfigured } from "@/modules/sms/server/gateway";
import { pushPublicKey } from "./push";
import { PUSH_EVENTS } from "../model";

/**
 * Everything the two notification views show (standard 6.1 §11.5): By event (default) and By
 * channel, over the same data. Staff events read the company's switches and texts; customer
 * events show where their own switches and texts live.
 */
export interface ChannelState {
  channel: Channel;
  /** On for this event (in-app: always). */
  isOn: boolean;
  /** Can be switched here (push, email of staff events). */
  switchable: boolean;
  /** Nobody can switch it off. */
  isAlways: boolean;
  /** The company's own text, or null when the default is used (in-app, email). */
  text: { subject: string | null; body: string } | null;
}

export interface EventSettings {
  event: NotificationEvent;
  isNew: boolean;
  channels: ChannelState[];
}

export interface ChannelSummary {
  channel: Channel;
  /** The company's master switch (in-app: always on; SMS/WhatsApp link: their own pages). */
  isOn: boolean;
  /** Whether the outside provider is set up (push keys, email key, SMS gateway). */
  isReady: boolean;
  events: string[];
}

export interface NotificationSettingsView {
  events: EventSettings[];
  channels: ChannelSummary[];
}

export async function loadNotificationSettings(
  db: SupabaseClient,
  tenantId: string,
): Promise<NotificationSettingsView> {
  const [rules, texts, settings] = await Promise.all([
    db.from("notification_rules").select("event_key, channel, is_on").eq("tenant_id", tenantId),
    db
      .from("notification_templates")
      .select("event_key, channel, subject, body")
      .eq("tenant_id", tenantId),
    db
      .from("tenant_settings")
      .select("is_push_notifications_on, is_email_notifications_on")
      .eq("tenant_id", tenantId)
      .maybeSingle(),
  ]);
  return buildNotificationSettings(
    (rules.data ?? []) as { event_key: string; channel: string; is_on: boolean }[],
    (texts.data ?? []) as {
      event_key: string;
      channel: string;
      subject: string | null;
      body: string | null;
    }[],
    {
      push:
        (settings.data as { is_push_notifications_on?: boolean } | null)
          ?.is_push_notifications_on !== false,
      email:
        (settings.data as { is_email_notifications_on?: boolean } | null)
          ?.is_email_notifications_on === true,
    },
    { push: pushPublicKey() !== null, email: isEmailConfigured(), sms: isSmsConfigured() },
  );
}

/** Pure part, for tests. */
export function buildNotificationSettings(
  rules: { event_key: string; channel: string; is_on: boolean }[],
  texts: { event_key: string; channel: string; subject: string | null; body: string | null }[],
  company: { push: boolean; email: boolean },
  ready: { push: boolean; email: boolean; sms: boolean },
): NotificationSettingsView {
  const rule = new Map(rules.map((r) => [`${r.event_key}|${r.channel}`, r.is_on]));
  const text = new Map(texts.map((r) => [`${r.event_key}|${r.channel}`, r]));
  const saved = new Set([...rules.map((r) => r.event_key), ...texts.map((r) => r.event_key)]);
  const defaultOn = (e: NotificationEvent, c: Channel) =>
    c === "push"
      ? PUSH_EVENTS.includes(e.key as (typeof PUSH_EVENTS)[number])
      : e.defaults.includes(c);

  const events: EventSettings[] = NOTIFICATION_EVENTS.map((event) => ({
    event,
    isNew: isNewEvent(event, saved),
    channels: event.channels.map((channel) => {
      const staff = event.audience === "staff";
      const isAlways = isAlwaysOn(event.key, channel);
      const switchable = staff && !isAlways && (channel === "push" || channel === "email");
      const own = text.get(`${event.key}|${channel}`);
      return {
        channel,
        isOn:
          isAlways || (rule.get(`${event.key}|${channel}`) ?? (staff && defaultOn(event, channel))),
        isAlways,
        switchable,
        text: own?.body ? { subject: own.subject, body: own.body } : null,
      };
    }),
  }));

  const uses = (c: Channel) =>
    events.filter((e) => e.channels.some((x) => x.channel === c && x.isOn)).map((e) => e.event.key);
  const channels: ChannelSummary[] = [
    { channel: "in_app", isOn: true, isReady: true, events: uses("in_app") },
    { channel: "push", isOn: company.push, isReady: ready.push, events: uses("push") },
    { channel: "email", isOn: company.email, isReady: ready.email, events: uses("email") },
    {
      channel: "sms",
      isOn: true,
      isReady: ready.sms,
      events: NOTIFICATION_EVENTS.filter((e) => e.channels.includes("sms")).map((e) => e.key),
    },
    {
      channel: "whatsapp_link",
      isOn: true,
      isReady: true,
      events: NOTIFICATION_EVENTS.filter((e) => e.channels.includes("whatsapp_link")).map(
        (e) => e.key,
      ),
    },
  ];
  return { events, channels };
}
