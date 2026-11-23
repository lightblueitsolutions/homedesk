import { readRequest, reply, str } from "@/core/auth/route";
import { serverKeyClient } from "@/core/auth/supabase";
import { isLinkCode, validStars } from "@/modules/messaging/model";
import { ratingAttempts } from "@/modules/messaging/server/throttle";

// The customer's rating (Phase 1 section 11.2). No one is signed in: the random link code is the
// only key. The database checks the code, the 7 days and the one submission, and stores only the
// stars and the comment. Each internet address is held to a few tries a minute.
export async function POST(request: Request, { params }: { params: Promise<{ code: string }> }) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  if (!ratingAttempts.allow(r.visitor.ip)) return reply({ state: "busy" }, 429);
  const { code } = await params;
  if (!isLinkCode(code)) return reply({ state: "not_found" }, 404);
  const pick = (v: unknown) => (validStars(v) ? v : null);
  const comment =
    r.body.comment === undefined || r.body.comment === null ? null : str(r.body.comment, 1000);
  if (comment === null && r.body.comment) return reply({ state: "invalid" }, 400);
  const { data, error } = await serverKeyClient().rpc("submit_rating", {
    p_token: code,
    p_product: pick(r.body.product),
    p_driver: pick(r.body.driver),
    p_service: pick(r.body.service),
    p_comment: comment,
  });
  if (error || !data) return reply({ state: "failed" }, 503);
  const state = (data as { state: string }).state;
  return reply({ state }, state === "thanks" ? 200 : state === "invalid" ? 400 : 409);
}
