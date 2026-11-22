export const dynamic = "force-dynamic";

/** Reports which deployment is answering. The page compares it with the one it loaded from. */
export function GET() {
  return Response.json(
    { id: process.env.NEXT_PUBLIC_BUILD_ID ?? "local" },
    { headers: { "Cache-Control": "no-store, max-age=0" } },
  );
}
