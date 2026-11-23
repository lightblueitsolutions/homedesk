import { cookies } from "next/headers";
import { readRequest, reply } from "@/core/auth/route";
import {
  cleanCode,
  cleanMobile,
  cleanRequest,
  ipBucket,
  isBookingCode,
} from "@/modules/booking/model";
import {
  SESSION_COOKIE,
  freeSlots,
  sendCode,
  sessionCookieOptions,
  sessionInfo,
  submitRequest,
  verifyCode,
} from "@/modules/booking/server/public";
import { bookingAttempts } from "@/modules/booking/server/throttle";

// The customer's booking link (Phase 3 section 9.1; DL-1441, DL-1450). No one is signed in: the
// link code is the first key, a one-time code by SMS the second. After the code the browser holds a
// 30-minute session cookie that only this link's routes receive. The database checks the link, the
// session and every limit again, and answers states only. Each internet address (an IPv6 address by
// its /64 block) is also held to 30 calls a minute here, in front of the database's own counters.
const ACTIONS = new Set(["send", "verify", "info", "slots", "submit"]);

export async function POST(
  request: Request,
  { params }: { params: Promise<{ code: string; action: string }> },
) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const { code, action } = await params;
  if (!isBookingCode(code) || !ACTIONS.has(action)) return reply({ state: "not_found" }, 404);
  if (!bookingAttempts.allow(ipBucket(r.visitor.ip))) return reply({ state: "busy" }, 429);
  const ip = r.visitor.ip;
  const store = await cookies();
  const token = store.get(SESSION_COOKIE)?.value;

  switch (action) {
    case "send": {
      const out = await sendCode(code, ip, r.body, cleanMobile(r.body.mobile));
      return reply(out, out.state === "sent" ? 200 : out.state === "failed" ? 503 : 409);
    }
    case "verify": {
      const out = await verifyCode(code, ip, r.body.otp_id, cleanCode(r.body.code));
      if (out.state === "ok" && out.token) {
        store.set(SESSION_COOKIE, out.token, sessionCookieOptions(code));
        return reply({ state: "ok" });
      }
      return reply({ state: out.state }, out.state === "failed" ? 503 : 409);
    }
    case "info": {
      const out = await sessionInfo(token, ip);
      return reply(out as unknown as Record<string, unknown>, out.state === "open" ? 200 : 409);
    }
    case "slots": {
      const out = await freeSlots(token, r.body.workspace_id, r.body.day);
      return reply(out, out.state === "open" ? 200 : 409);
    }
    case "submit": {
      // A filled hidden field (a bot): answer like a refusal, make nothing.
      if (typeof r.body.website === "string" && r.body.website !== "")
        return reply({ state: "invalid" }, 400);
      const req = cleanRequest(r.body.request);
      if (!req) return reply({ state: "invalid" }, 400);
      const out = await submitRequest(token, ip, req);
      return reply(out, out.state === "thanks" ? 200 : out.state === "failed" ? 503 : 409);
    }
  }
  return reply({ state: "not_found" }, 404);
}
