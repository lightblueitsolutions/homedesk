import { getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { displayMark, screenDisplay } from "@/core/display/mark";

/**
 * The signed-in person's company words (standard 3.2) and screen display switches (standard 9.4 and
 * 12.6). Open screens ask every half minute and refresh when the Owner has changed one, so everyone
 * sees the new word, and hidden phone numbers, without reloading.
 */
export async function GET() {
  const access = await getAccess();
  if (!access || access.kind !== "staff") {
    return Response.json(
      { error: "signed_out" },
      { status: 401, headers: { "Cache-Control": "no-store" } },
    );
  }
  const { data } = await (
    await userClient()
  )
    .from("tenant_settings")
    .select("clock_show_date, mask_phones")
    .eq("tenant_id", access.tenantId)
    .maybeSingle();
  // Nothing read: leave the switches out, and the open screen stays as it is until the next time.
  return Response.json(
    { words: access.words, display: data ? displayMark(screenDisplay(data)) : undefined },
    { headers: { "Cache-Control": "no-store, max-age=0" } },
  );
}
