import { after } from "next/server";
import { isEmailConfigured } from "@/core/auth/email";
import { getAccess } from "@/core/auth/access";
import { isUuid, readRequest, reply, str } from "@/core/auth/route";
import { currentSessionId, emailCode } from "@/core/auth/sign-in";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import { codeRequests, passwordChecks, signInAttempts } from "@/core/auth/throttle";
import { keyedDoor } from "@/core/idempotency/server";
import { makeReportFile } from "@/modules/reports/server/make";
import { REPORT_FILES } from "@/modules/reports/server/files-db";

// The full company download (docs/reports.md section 6). Also open to the Super Admin of a company
// scheduled for removal, whose session allows only this and /export. The answer comes at once; the
// zips are made after it by this same run, and by the every-minute run when that did not finish.
export const maxDuration = 300;

const ERRORS = new Set([
  "not_allowed",
  "not_found",
  "not_ready",
  "link_ended",
  "value_invalid",
  "request_key_used",
]);

/** The person's own downloads of the last seven days. */
export async function GET() {
  const access = await getAccess();
  if (access?.kind !== "staff") return reply({ error: "signed_out" }, 401);
  const { data, error } = await (await userClient()).rpc("company_downloads");
  if (error)
    return reply(
      { error: error.code === "42501" ? "not_allowed" : "unavailable" },
      error.code === "42501" ? 403 : 503,
    );
  return reply(data as Record<string, unknown>);
}

export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const access = await getAccess();
  const sessionId = access?.kind === "staff" ? await currentSessionId() : null;
  if (access?.kind !== "staff" || !sessionId) return reply({ error: "signed_out" }, 401);
  if (!access.isOwner) return reply({ error: "not_allowed" }, 403);

  const action = str(r.body.action, 20);
  // A password or a code is an attempt to sign in; opening one of many zips is not.
  if ((action === "ask" || action === "send_code") && !signInAttempts.allow(r.visitor.ip))
    return reply({ error: "address_blocked" }, 429);
  let args: Record<string, unknown>;
  if (action === "send_code") {
    if (!codeRequests.allow(r.visitor.ip)) return reply({ error: "too_many_codes" }, 429);
    args = { email_ready: isEmailConfigured() };
  } else if (action === "ask") {
    const code = str(r.body.code, 10);
    const password = str(r.body.password);
    if (code === null && password === null) return reply({ error: "value_invalid" }, 400);
    args = code !== null ? { code } : { password };
  } else if (action === "open") {
    const part = r.body.part;
    if (!isUuid(r.body.id) || typeof part !== "number" || !Number.isInteger(part) || part < 1)
      return reply({ error: "value_invalid" }, 400);
    args = { id: r.body.id, part };
  } else return reply({ error: "not_found" }, 404);

  const door = () =>
    keyedDoor(
      "company_download_action",
      sessionId,
      r.visitor.ip,
      action,
      args,
      (r.body as { requestKey?: unknown }).requestKey,
    );
  // A password is checked slowly on purpose, so only a few at a time (as at sign-in).
  const done = action === "ask" ? await passwordChecks.run(door) : await door();
  if (!done) return reply({ error: "unavailable" }, 503);
  if (done.error) {
    const hint = done.error.hint ?? "";
    if (ERRORS.has(hint)) return reply({ error: hint }, hint === "not_allowed" ? 403 : 400);
    return reply({ error: "unavailable" }, 503);
  }
  const d = (done.data ?? {}) as Record<string, string | number | undefined>;

  if (action === "send_code") {
    if (d.outcome !== "sent" || !d.code || !d.email) return reply({ outcome: d.outcome });
    const sent = await emailCode(String(d.email), String(d.code), { username: access.username });
    return reply({ outcome: sent ? "sent" : "code_not_sent", email: d.email });
  }
  if (action === "ask") {
    if (d.outcome === "ok" && typeof d.id === "string") {
      const id = d.id;
      const stopAt = Date.now() + 200_000;
      after(() => makeReportFile(serverKeyClient(), id, stopAt));
    }
    return reply({ outcome: d.outcome });
  }
  const { data, error } = await serverKeyClient()
    .storage.from(REPORT_FILES)
    .createSignedUrl(String(d.path), 60, { download: zipName(access.company, d) });
  return error || !data ? reply({ error: "unavailable" }, 503) : reply({ url: data.signedUrl });
}

/** "homedesk-demo-healthcare-2026-12-26-02-of-17.zip": the zips stand in order in any folder. */
function zipName(company: string, d: Record<string, string | number | undefined>): string {
  const name = company
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "")
    .slice(0, 40);
  const width = String(d.parts).length;
  const which = Number(d.parts) > 1 ? `-${String(d.part).padStart(width, "0")}-of-${d.parts}` : "";
  return `homedesk-${name || "company"}-${d.day}${which}.zip`;
}
