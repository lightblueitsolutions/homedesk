import { getAccess } from "@/core/auth/access";
import { isEmailConfigured, sendEmail } from "@/core/auth/email";
import { isUuid, readRequest, reply, str } from "@/core/auth/route";
import { siteOrigin } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import { isRequestKey, keyedDoor, partKey } from "@/core/idempotency/server";
import { t } from "@/core/i18n";
import { getSupportContact } from "@/core/regional/server";
import { expandShortMapLink, isMapLink } from "@/modules/customers/lib/mapLink";
import {
  cleanPoint,
  isEmail,
  locateErrorKey,
  locateUrl,
  type LocateErrorKey,
  type NewLink,
} from "@/modules/locate/model";
import { loadJobLocation, loadRequestPoint } from "@/modules/locate/server/data";
import { emailSends } from "@/modules/locate/server/throttle";

// Every staff action on customer location links (DL-1200 to DL-1214). One server-only database call
// acts as the caller's live session, records the verified visitor address and runs the action; the
// database checks the company switch, the permission and the order itself (PR 5 pattern). The link
// code is handed back once, here, and never stored or logged by HomeDesk.

const ACTIONS = [
  "new_link",
  "attach",
  "set_point",
  "revoke",
  "save_settings",
  "status",
  "job",
] as const;
type Action = (typeof ACTIONS)[number];

const fail = (error: LocateErrorKey, status = 400) => reply({ error }, status);

export async function POST(request: Request, ctx: { params: Promise<{ action: string }> }) {
  const { action } = await ctx.params;
  if (!(ACTIONS as readonly string[]).includes(action)) return fail("not_found", 404);
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const me = await getAccess();
  if (!me || me.kind !== "staff") return fail("not_signed_in", 401);
  const body = r.body;

  // A first-entry link's point so far: a plain read as the person (only its maker can see it).
  if (action === "status") {
    if (!isUuid(body.requestId)) return fail("value_invalid");
    const s = await loadRequestPoint(await userClient(), body.requestId);
    if (!s) return fail("not_found", 404);
    return reply({ point: s.point, accuracy: s.accuracy, ended: s.ended });
  }

  // An order's location panel: a read as the person (the database decides what they may see).
  if (action === "job") {
    if (!isUuid(body.jobId)) return fail("value_invalid");
    const location = await loadJobLocation(await userClient(), body.jobId);
    if (!location) return fail("not_found", 404);
    return reply({ location });
  }

  const sessionId = await currentSessionId();
  if (!sessionId) return fail("not_signed_in", 401);

  let args: Record<string, unknown> | null = null;
  let email: string | null = null;
  switch (action as Exclude<Action, "status" | "job">) {
    case "new_link": {
      const channel = body.channel;
      if (channel !== "whatsapp" && channel !== "email" && channel !== "copy") break;
      if (channel === "email") {
        email = str(body.email, 254)?.trim() ?? null;
        if (!email || !isEmail(email)) return fail("email_invalid");
        if (!isEmailConfigured()) return fail("email_not_configured");
        if (!emailSends.allow(me.staffId)) return fail("locate_too_many", 429);
      }
      if (isUuid(body.jobId)) args = { job_id: body.jobId, channel };
      else if (isUuid(body.branchId)) args = { branch_id: body.branchId, channel };
      break;
    }
    case "attach":
      if (
        isUuid(body.requestId) &&
        Array.isArray(body.jobIds) &&
        body.jobIds.length > 0 &&
        body.jobIds.length <= 20 &&
        body.jobIds.every(isUuid)
      )
        args = { request_id: body.requestId, job_ids: body.jobIds };
      break;
    case "set_point": {
      if (!isUuid(body.jobId)) break;
      if (body.source === "pin") {
        const p = cleanPoint(body.latitude, body.longitude);
        if (p) args = { job_id: body.jobId, source: "pin", ...p };
      } else if (body.source === "map_link") {
        const typed = str(body.link, 2000)?.trim() ?? "";
        if (!typed || !isMapLink(typed)) return fail("location_link_invalid");
        const full = await expandShortMapLink(typed);
        if (!full) return fail("locate_link_no_point");
        args = { job_id: body.jobId, source: "map_link", link: full };
      }
      break;
    }
    case "revoke":
      if (isUuid(body.requestId)) args = { request_id: body.requestId };
      break;
    case "save_settings":
      if (
        typeof body.on === "boolean" &&
        Number.isInteger(body.hours) &&
        Number.isInteger(body.uses)
      )
        args = { on: body.on, hours: body.hours, uses: body.uses };
      break;
  }
  if (!args) return fail("value_invalid");

  const requestKey = (body as { requestKey?: unknown }).requestKey;
  const { data, error } = await keyedDoor(
    "locate_action",
    sessionId,
    r.visitor.ip,
    action,
    args,
    requestKey,
  );
  if (error) {
    const key = locateErrorKey(error.hint);
    if (key === "failed") return fail("failed", 503);
    return fail(key, error.code === "42501" ? 403 : error.code === "P0002" ? 404 : 400);
  }
  const out = ((data ?? {}) as { data?: Record<string, unknown> }).data ?? {};

  if (action !== "new_link") return reply(out);

  const link: NewLink = {
    requestId: String(out.request_id),
    url: locateUrl(siteOrigin(request), String(out.code)),
    expiresAt: String(out.expires_at),
    tradeName: String(out.trade_name ?? ""),
    countryCode: String(out.country_code ?? ""),
    mobile: typeof out.mobile === "string" ? out.mobile : null,
  };
  if (email) {
    const sent = await sendEmail(
      {
        to: email,
        subject: t("locate.email.subject", { branch: link.tradeName }),
        text: t("locate.email.text", { branch: link.tradeName, url: link.url }),
        // Standard 2.3: the company's support contact at the foot (DL-2346).
        support: await getSupportContact(me.tenantId),
      },
      { kind: "locate_link" },
    );
    if (!sent.sent) {
      // The link would never reach the customer: stop it, so no unsent link stays live.
      await keyedDoor(
        "locate_action",
        sessionId,
        r.visitor.ip,
        "revoke",
        { request_id: link.requestId },
        isRequestKey(requestKey) ? partKey(requestKey, "undo") : null,
      );
      return fail(sent.reason === "not_configured" ? "email_not_configured" : "email_failed", 503);
    }
  }
  return reply({ link });
}
