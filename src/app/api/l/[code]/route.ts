import { readRequest, reply } from "@/core/auth/route";
import { captureLocation } from "@/modules/locate/server/public";
import { captureAttempts } from "@/modules/locate/server/throttle";

// The customer's location save (DL-1201). No one is signed in: the random link code is the only key.
// The database checks the code, expiry, uses and the company switch, and stores only the point.
// Each internet address is held to a few saves a minute; wrong codes are counted in the database.
export async function POST(request: Request, { params }: { params: Promise<{ code: string }> }) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  if (!captureAttempts.allow(r.visitor.ip)) return reply({ state: "busy" }, 429);
  const { code } = await params;
  const state = await captureLocation(code, r.visitor.ip, r.body);
  const status =
    state === "saved"
      ? 200
      : state === "invalid" || state === "no_point"
        ? 400
        : state === "not_found"
          ? 404
          : state === "failed"
            ? 503
            : 409;
  return new Response(JSON.stringify({ state }), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "Referrer-Policy": "no-referrer",
    },
  });
}
