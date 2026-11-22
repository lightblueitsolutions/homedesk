import { reply, readRequest, str } from "@/core/auth/route";
import { signInWithPassword } from "@/core/auth/sign-in";

export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const portal = r.body.portal === "platform" ? "platform" : "staff";
  const username = str(r.body.username, 60);
  const password = str(r.body.password, 200);
  if (!username || !password) return reply({ error: "invalid" }, 400);
  const result = await signInWithPassword(portal, username, password, r.visitor);
  if (result.ok) return reply({ next: result.next });
  const statusFor = {
    invalid: 401,
    address_blocked: 429,
    code_not_sent: 503,
    unavailable: 503,
  } as const;
  return reply({ error: result.error }, statusFor[result.error]);
}
