import { handleSendEmailHook } from "@/core/auth/send-email-hook";

// Supabase Auth's Send Email Hook (standard 6.1 §11.6, DL-3850). Called by Supabase, never by a
// browser: no sign-in cookie is read, the hook secret signature is checked instead. A POST
// handler is never cached, so it needs no segment setting.

export async function POST(request: Request) {
  const tooLarge = () =>
    Response.json({ error: { http_code: 413, message: "too_large" } }, { status: 413 });
  if (Number(request.headers.get("content-length") ?? 0) > 64_000) return tooLarge();
  const raw = await request.text();
  if (raw.length > 64_000) return tooLarge();
  const outcome = await handleSendEmailHook(raw, request.headers);
  return Response.json(outcome.body, {
    status: outcome.status,
    headers: { "Cache-Control": "no-store" },
  });
}
