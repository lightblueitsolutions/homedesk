import { reply, readRequest } from "@/core/auth/route";
import { switchToApp } from "@/core/auth/two-factor-steps";

/** Back to the authenticator code after choosing an email code. */
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  return (await switchToApp()) ? reply({ ok: true }) : reply({ error: "not_waiting" }, 400);
}
