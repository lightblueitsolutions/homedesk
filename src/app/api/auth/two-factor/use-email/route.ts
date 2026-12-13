import { reply, readRequest } from "@/core/auth/route";
import { switchToEmail } from "@/core/auth/two-factor-steps";

/** Send an email code instead of the authenticator code (after a password only). */
export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const outcome = await switchToEmail(r.visitor.ip);
  return outcome === "sent" ? reply({ ok: true }) : reply({ error: outcome }, 400);
}
