import { reply } from "@/core/auth/route";
import { serverKeyClient } from "@/core/auth/supabase";
import { MAX_BODY_BYTES, passFromHeader, uploadPoints } from "@/modules/driver-app/model";

// The Android driver app's background tracker sends its saved points here (DL-4204). No sign-in
// cookie (the app may be closed): the request carries the upload pass the signed-in app received,
// and the database checks the pass, the session, the person and the job on every call. Answers
// never echo what was sent and are never cached.
export async function POST(request: Request) {
  const pass = passFromHeader(request.headers.get("authorization"));
  if (!pass) return reply({ error: "pass_invalid" }, 401);
  const length = Number(request.headers.get("content-length") ?? "0");
  if (length > MAX_BODY_BYTES) return reply({ error: "too_large" }, 413);
  const text = await request.text();
  if (text.length > MAX_BODY_BYTES) return reply({ error: "too_large" }, 413);
  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    return reply({ error: "bad_request" }, 400);
  }
  const points = uploadPoints(body);
  if (!points) return reply({ error: "bad_request" }, 400);

  const { data, error } = await serverKeyClient().rpc("driver_app_upload", {
    p_pass: pass,
    p_points: points,
  });
  if (error) {
    if (error.hint === "pass_invalid" || error.hint === "signed_out")
      return reply({ error: error.hint }, 401);
    if (error.code === "22023") return reply({ error: "bad_request" }, 400);
    return reply({ error: "failed" }, 503);
  }
  const r = (data ?? {}) as { accepted?: number; skipped?: number; job_open?: boolean };
  return reply({
    accepted: r.accepted ?? 0,
    skipped: r.skipped ?? 0,
    jobOpen: r.job_open === true,
  });
}
