import "server-only";
import { sendEmail } from "@/core/auth/email";
import { t } from "@/core/i18n";
import { consoleOrigin } from "../model";
import { hash, newToken, outbox } from "./door";

// The console's emails, all through the one shared sender. Only the set-up email carries a link.

interface Waiting {
  id: string;
  kind: "setup" | "lock" | "backup_code";
  details: { ip?: string | null; at?: string } | null;
  to: string[];
}

const when = (iso: string | undefined): string =>
  `${new Date(iso ?? Date.now()).toISOString().slice(0, 16).replace("T", " ")} UTC`;

export async function sendSignInCode(to: string, code: string): Promise<boolean> {
  const sent = await sendEmail({
    to,
    subject: t("console.email.codeSubject", { code }),
    text: t("console.email.codeText", { code }),
  });
  return sent.sent;
}

/** Sends every console email that is waiting. `site` is any address of this HomeDesk site. */
export async function sendWaitingEmails(site: string): Promise<number> {
  const waiting = (await outbox("take")) as unknown as Waiting[];
  let sent = 0;
  for (const w of Array.isArray(waiting) ? waiting : []) {
    const message = await messageFor(w, site);
    const results = message
      ? await Promise.all(w.to.map((to) => sendEmail({ to, ...message })))
      : [];
    const ok = message !== null && results.every((r) => r.sent);
    await outbox(ok ? "sent" : "failed", w.id);
    if (ok) sent += 1;
  }
  return sent;
}

async function messageFor(w: Waiting, site: string) {
  if (w.kind === "setup") {
    // Made only now, so the link itself is never stored anywhere: the database keeps its hash.
    const token = newToken();
    if ((await outbox("link", w.id, hash(token))).outcome !== "ok") return null;
    return {
      subject: t("console.email.setupSubject"),
      text: t("console.email.setupText", { link: `${consoleOrigin(site)}/set-up#${token}` }),
    };
  }
  const facts = { at: when(w.details?.at), ip: w.details?.ip ?? t("console.unknown") };
  return w.kind === "lock"
    ? { subject: t("console.email.lockSubject"), text: t("console.email.lockText", facts) }
    : { subject: t("console.email.backupSubject"), text: t("console.email.backupText", facts) };
}
