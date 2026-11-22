import { reply, readRequest } from "@/core/auth/route";
import { resendSessionCode } from "@/core/auth/sign-in";

export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const outcome = await resendSessionCode(r.visitor);
  return outcome === "sent" ? reply({ ok: true }) : reply({ error: outcome }, 400);
}
