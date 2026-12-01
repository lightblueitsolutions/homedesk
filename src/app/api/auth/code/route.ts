import { isCode } from "@/core/auth/password-policy";
import { reply, readRequest, str } from "@/core/auth/route";
import { chosenLandingPath, verifySessionCode } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import { getAccess } from "@/core/auth/access";

export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const code = str(r.body.code, 10);
  if (!code || !isCode(code)) return reply({ error: "wrong" }, 400);
  const outcome = await verifySessionCode(code, r.visitor);
  if (outcome !== "ok") return reply({ error: outcome }, 400);
  const access = await getAccess();
  const usual =
    access?.kind === "platform" ? "/platform" : access?.landing === "field" ? "/field" : "/";
  const next = await chosenLandingPath(
    access?.kind === "platform" ? "platform" : "staff",
    usual,
    await userClient(),
  );
  return reply({ next });
}
