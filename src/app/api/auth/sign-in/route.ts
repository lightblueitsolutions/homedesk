import { reply, readRequest, str } from "@/core/auth/route";
import { signInWithPassword } from "@/core/auth/sign-in";

export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const portal = r.body.portal === "platform" ? "platform" : "staff";
  const username = str(r.body.username, 60);
  const password = str(r.body.password, 200);
  if (!username || !password) return reply({ error: "invalid" }, 400);
  const result = await signInWithPassword(portal, username, password, r.visitor);
  return result.ok
    ? reply({ next: result.next })
    : reply({ error: result.error }, result.error === "unavailable" ? 503 : 400);
}
