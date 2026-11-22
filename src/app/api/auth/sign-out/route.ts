import { reply, readRequest } from "@/core/auth/route";
import { signOut } from "@/core/auth/sign-in";

export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  await signOut(r.body.reason === "idle" ? "idle" : "signed_out");
  return reply({ ok: true });
}
