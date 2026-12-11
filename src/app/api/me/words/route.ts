import { getAccess } from "@/core/auth/access";

export const dynamic = "force-dynamic";

/**
 * The signed-in person's company words (standard 3.2). Open screens ask every half minute and
 * refresh when the Owner has changed them, so everyone sees the new word without reloading.
 */
export async function GET() {
  const access = await getAccess();
  if (!access || access.kind !== "staff") {
    return Response.json(
      { error: "signed_out" },
      { status: 401, headers: { "Cache-Control": "no-store" } },
    );
  }
  return Response.json(
    { words: access.words },
    { headers: { "Cache-Control": "no-store, max-age=0" } },
  );
}
