import { NextResponse } from "next/server";
import { visitorIp } from "@/core/auth/request";
import { loadTracking } from "@/modules/field/server/tracking";

// The tracking page refreshes itself from here every 20 seconds. Public (no sign-in); answers
// only what the page may show, never cached, never indexed.
export async function GET(request: Request, ctx: { params: Promise<{ code: string }> }) {
  const { code } = await ctx.params;
  // Without an answer the page keeps what it shows and asks again (DL-6231).
  const data = await loadTracking(code, visitorIp(request.headers), false).catch(() => null);
  if (!data)
    return new NextResponse(null, { status: 503, headers: { "Cache-Control": "no-store" } });
  return NextResponse.json(data, {
    headers: {
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "Referrer-Policy": "no-referrer",
    },
  });
}
