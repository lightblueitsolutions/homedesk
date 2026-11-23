import { NextResponse } from "next/server";
import { visitorIp } from "@/core/auth/request";
import { loadTracking } from "@/modules/field/server/tracking";

// The tracking page refreshes itself from here every 20 seconds. Public (no sign-in); answers
// only what the page may show, never cached, never indexed.
export async function GET(request: Request, ctx: { params: Promise<{ code: string }> }) {
  const { code } = await ctx.params;
  const data = await loadTracking(code, visitorIp(request.headers), false);
  return NextResponse.json(data, {
    headers: {
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "Referrer-Policy": "no-referrer",
    },
  });
}
