import { cookies } from "next/headers";
import { isCode } from "@/core/auth/password-policy";
import { isUuid, reply, readRequest, str } from "@/core/auth/route";
import { finishCodeSignIn } from "@/core/auth/sign-in";

export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const store = await cookies();
  const challenge = store.get("hd_code_challenge")?.value;
  const code = str(r.body.code, 10);
  if (!isUuid(challenge)) return reply({ error: "expired" }, 400);
  if (!code || !isCode(code)) return reply({ error: "wrong" }, 400);
  const result = await finishCodeSignIn(challenge, code, r.visitor);
  if (!result.ok) {
    if (result.error !== "wrong") store.delete("hd_code_challenge");
    return reply({ error: result.error }, 400);
  }
  store.delete("hd_code_challenge");
  return reply({ next: result.next });
}
