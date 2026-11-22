import { reply, readRequest, str } from "@/core/auth/route";
import { redeemLink } from "@/core/auth/links";

export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const token = str(r.body.token, 100);
  const password = str(r.body.password, 200);
  const username = r.body.username === undefined ? undefined : (str(r.body.username, 60) ?? "");
  if (!token || !password) return reply({ error: "invalid" }, 400);
  const result = await redeemLink(token, password, r.visitor.ip, username);
  return result.ok ? reply({ username: result.username }) : reply({ error: result.error }, 400);
}
