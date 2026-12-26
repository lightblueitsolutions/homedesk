import "server-only";
import { sendEmail } from "@/core/auth/email";
import { consoleOrigin, momentText } from "../model";
import { t } from "../words";
import { hash, newToken, outbox } from "./door";

// The console's emails, all through the one shared sender. Only the set-up email carries a link.

interface Waiting {
  id: string;
  kind: "setup" | "lock" | "backup_code";
  details: { ip?: string | null; at?: string } | null;
  to: string;
}

export async function sendSignInCode(to: string, code: string): Promise<boolean> {
  const sent = await sendEmail(
    {
      to,
      subject: t("console.email.codeSubject", { code }),
      text: t("console.email.codeText", { code }),
    },
    { kind: "console_code" },
  );
  return sent.sent;
}

/** Sends every console email that is waiting. `site` is any address of this HomeDesk site. */
export async function sendWaitingEmails(site: string): Promise<number> {
  const waiting = (await outbox("take")) as unknown as Waiting[];
  // Each on its own: a slow or failing address holds up nobody else's email. Five start in each
  // second, so that a burst leaves room at the email service for staff sign-in codes.
  const results = await Promise.all(
    (Array.isArray(waiting) ? waiting : []).map(async (w, n) => {
      const second = Math.floor(n / 5);
      if (second) await new Promise((done) => setTimeout(done, second * 1000));
      const message = await messageFor(w, site);
      const ok =
        message !== null &&
        (await sendEmail({ to: w.to, ...message }, { kind: `console_${w.kind}` })).sent;
      await outbox(ok ? "sent" : "failed", w.id);
      return ok;
    }),
  );
  return results.filter(Boolean).length;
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
  const facts = {
    at: momentText(w.details?.at ?? Date.now()),
    ip: w.details?.ip ?? t("console.unknown"),
  };
  return w.kind === "lock"
    ? { subject: t("console.email.lockSubject"), text: t("console.email.lockText", facts) }
    : { subject: t("console.email.backupSubject"), text: t("console.email.backupText", facts) };
}
