import "server-only";
import { serverKeyClient } from "@/core/auth/supabase";
import { isEmailConfigured, sendEmail } from "@/core/auth/email";
import { t } from "@/core/i18n";
import { fillTemplate } from "@/core/notifications/catalogue";
import { bellText, safeLinkPath } from "../model";

/**
 * Alert emails to staff (standard 6.1 §11.2; DL-3527). The dispatcher (app.notify) puts an email
 * in the outbox only when the company and the event have email on; this sends what is waiting,
 * after the save, so a failed email never fails the save. Nothing is taken while no email
 * provider is set up (DL-029): waiting emails older than a day are then never sent.
 */
interface DueEmail {
  outbox_id: string;
  tenant_id: string;
  event_key: string;
  params: Record<string, unknown> | null;
  link_path: string | null;
  to_email: string | null;
  to_name: string | null;
  subject: string | null;
  body: string | null;
}

/** Subject and text of one alert email: the company's text, or the default built from the bell text. */
export function emailFor(
  e: Omit<DueEmail, "outbox_id" | "tenant_id" | "to_email">,
  origin: string,
) {
  const values: Record<string, string> = {};
  for (const [k, v] of Object.entries(e.params ?? {}))
    if (typeof v === "string" || typeof v === "number") values[k] = String(v);
  const { key, vars } = bellText({ event_key: e.event_key, params: e.params ?? {} });
  const line = t(key, vars);
  const link = safeLinkPath(e.link_path);
  const open = link ? `\n\n${t("messaging.email.open", { link: `${origin}${link}` })}` : "";
  return {
    subject: e.subject ? fillTemplate(e.subject, values) : t("messaging.email.subject", { line }),
    text: `${e.body ? fillTemplate(e.body, values) : line}${open}`,
  };
}

export async function deliverDueEmails(tenantId: string | null): Promise<number> {
  if (!isEmailConfigured()) return 0;
  const origin = process.env.NEXT_PUBLIC_SITE_URL?.replace(/\/+$/, "") ?? "";
  const db = serverKeyClient();
  const { data, error } = await db.rpc("notification_email_take_due", {
    p_tenant_id: tenantId,
    p_limit: 50,
  });
  if (error || !Array.isArray(data)) return 0;
  const rows = data as DueEmail[];
  const results = await Promise.allSettled(
    rows.map(async (r) => {
      if (!r.to_email) return "no_address" as const;
      const m = emailFor(r, origin);
      const res = await sendEmail({ to: r.to_email, subject: m.subject, text: m.text });
      return res.sent ? ("sent" as const) : res.reason;
    }),
  );
  let sent = 0;
  await Promise.allSettled(
    results.map((res, i) => {
      const outcome = res.status === "fulfilled" ? res.value : "failed";
      if (outcome === "sent") sent += 1;
      return db.rpc("notification_email_done", {
        p_outbox_id: rows[i]!.outbox_id,
        p_outcome: outcome,
      });
    }),
  );
  return sent;
}
