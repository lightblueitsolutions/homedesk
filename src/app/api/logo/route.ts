import { getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { LOGO_BUCKET, isLogoPath, logoMime, logoPathType } from "@/modules/access/logos/model";

// A company's or location's square logo (standard 6.1 §2.3, §3.3), read as the signed-in person:
// storage gives only the person's own company's logos. Every upload is a new file name, so the
// browser may keep a copy.
export async function GET(request: Request) {
  const path = new URL(request.url).searchParams.get("path") ?? "";
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !isLogoPath(path) || !path.startsWith(`${me.tenantId}/`)) {
    return new Response(null, { status: 404 });
  }
  const db = await userClient();
  const { data, error } = await db.storage.from(LOGO_BUCKET).download(path);
  const type = logoPathType(path);
  if (error || !data || !type) return new Response(null, { status: 404 });
  return new Response(data, {
    headers: {
      "Content-Type": logoMime(type),
      "Cache-Control": "private, max-age=31536000, immutable",
      "X-Content-Type-Options": "nosniff",
    },
  });
}
