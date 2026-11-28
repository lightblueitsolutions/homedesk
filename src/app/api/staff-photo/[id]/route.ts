import { NextResponse } from "next/server";
import { getAccess } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";

// A staff picture for signed-in staff of the same company (the staff screens). "me" is the
// signed-in person. Never cached by shared caches; the database checks the company.
export async function GET(_request: Request, ctx: { params: Promise<{ id: string }> }) {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return new NextResponse(null, { status: 401 });
  const { id } = await ctx.params;
  const staffId = id === "me" ? me.staffId : id;
  if (!isUuid(staffId)) return new NextResponse(null, { status: 404 });
  const { data } = await (await userClient()).rpc("staff_photo", { p_staff_id: staffId });
  const photo = data as { mime_type: string; data: string } | null;
  if (!photo) return new NextResponse(null, { status: 404 });
  return new NextResponse(Buffer.from(photo.data, "base64"), {
    headers: {
      "Content-Type": photo.mime_type,
      "Cache-Control": "private, max-age=60",
      "X-Content-Type-Options": "nosniff",
    },
  });
}
