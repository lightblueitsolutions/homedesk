import { NextResponse } from "next/server";
import { serverKeyClient } from "@/core/auth/supabase";
import { isTrackingCode } from "@/modules/field/model";

// The technician's picture on the customer's tracking page. Public (no sign-in): the database
// checks the link code, the order's state and that the company shows driver details, and returns
// nothing otherwise. Never indexed.
export async function GET(_request: Request, ctx: { params: Promise<{ code: string }> }) {
  const { code } = await ctx.params;
  if (!isTrackingCode(code)) return new NextResponse(null, { status: 404 });
  const { data } = await serverKeyClient().rpc("tracking_staff_photo", { p_token: code });
  const photo = data as { mime_type: string; data: string } | null;
  if (!photo) return new NextResponse(null, { status: 404 });
  return new NextResponse(Buffer.from(photo.data, "base64"), {
    headers: {
      "Content-Type": photo.mime_type,
      "Cache-Control": "private, max-age=60",
      "X-Robots-Tag": "noindex, nofollow",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
    },
  });
}
