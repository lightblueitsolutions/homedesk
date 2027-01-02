import "server-only";
import { serverKeyClient } from "@/core/auth/supabase";
import { isEmailConfigured, sendEmail } from "@/core/auth/email";
import { NEUTRAL_WORDS, parseWords, t, withWords, type CompanyWords } from "@/core/i18n";
import { fillTemplate } from "@/core/notifications/catalogue";
import { FALLBACK_REGIONAL, bindFormats, type Formats } from "@/core/regional/bound";
import { resolveRegional, type CompanyRegionalRow } from "@/core/regional/formats";
import { bellText } from "../bell-text";
import { safeLinkPath } from "../model";
import { alertValues } from "./company-texts";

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
  subject: string | null;
  body: string | null;
  /** The company's words and formats: nobody is signed in when this runs. */
  words?: unknown;
  regional?: unknown;
}

/** Subject and text of one alert email: the company's text, or the default built from the bell text. */
export function emailFor(
  e: Omit<DueEmail, "outbox_id" | "tenant_id" | "to_email">,
  origin: string,
) {
  const words: CompanyWords = parseWords(e.words) ?? NEUTRAL_WORDS;
  const formats: Formats = bindFormats(
    e.regional ? resolveRegional(e.regional as CompanyRegionalRow, null) : FALLBACK_REGIONAL,
  );
  return withWords(words, () => {
    const values = alertValues(e, formats, words);
    const { key, vars } = bellText({ event_key: e.event_key, params: e.params ?? {} }, formats);
    const line = t(key, vars);
    const link = origin ? safeLinkPath(e.link_path) : null;
    const open = link ? `\n\n${t("messaging.email.open", { link: `${origin}${link}` })}` : "";
    const subject = e.subject
      ? fillTemplate(e.subject, values)
      : t("messaging.email.subject", { line });
    return {
      // One line only: a subject never carries a line break from a value.
      subject: subject.replace(/\s+/g, " ").trim(),
      text: `${e.body ? fillTemplate(e.body, values) : line}${open}`,
    };
  });
}

const EMAILS_PER_SECOND = 4;
const EMAILS_PER_RUN = 50;

type Outcome = "sent" | "no_address" | "not_configured" | "failed" | "later";

async function sendOne(r: DueEmail, origin: string): Promise<Outcome> {
  if (!r.to_email) return "no_address";
  const m = emailFor(r, origin);
  const res = await sendEmail(
    { to: r.to_email, subject: m.subject, text: m.text },
    { kind: "staff-alert", reference: `staff-alert-${r.outbox_id}`, oneCopy: true },
  );
  if (res.sent) return "sent";
  return res.mayRetry ? "later" : res.reason;
}

export async function deliverDueEmails(tenantId: string | null): Promise<number> {
  if (!isEmailConfigured()) return 0;
  const origin = process.env.NEXT_PUBLIC_SITE_URL?.replace(/\/+$/, "") ?? "";
  const db = serverKeyClient();
  let sent = 0;
  // A few at a time, once a second: the email service refuses bursts, and sign-in codes go out
  // through the same account (DL-5252). Each few are taken just before they go: a taken email is never
  // taken again, so a run that stops half-way leaves at most these few unsent.
  for (let taken = 0; taken < EMAILS_PER_RUN; taken += EMAILS_PER_SECOND) {
    if (taken > 0) await new Promise((next) => setTimeout(next, 1_000));
    const { data, error } = await db.rpc("notification_email_take_due", {
      p_tenant_id: tenantId,
      p_limit: EMAILS_PER_SECOND,
    });
    if (error || !Array.isArray(data) || data.length === 0) break;
    const group = data as DueEmail[];
    const outcomes = await Promise.all(
      group.map((r) => sendOne(r, origin).catch(() => "failed" as const)),
    );
    await Promise.allSettled(
      group.map((r, n) => {
        if (outcomes[n] === "sent") sent += 1;
        return db.rpc("notification_email_done", {
          p_outbox_id: r.outbox_id,
          p_outcome: outcomes[n],
        });
      }),
    );
    if (group.length < EMAILS_PER_SECOND) break;
  }
  return sent;
}
