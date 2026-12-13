import { NextResponse } from "next/server";
import { siteOrigin } from "@/core/auth/request";
import { t } from "@/core/i18n";

/**
 * The November connector link (DL-1000). It has moved to /connect-ai (standard 6.1 §22.1); an AI
 * app still set up with the old link gets "gone" and the new link, in plain words.
 */
function gone(req: Request) {
  const link = `${siteOrigin(req)}/connect-ai`;
  return NextResponse.json(
    { error: "gone", error_description: t("aiAssistant.mcp.moved", { link }), link },
    { status: 410, headers: { "cache-control": "no-store", link: `<${link}>; rel="alternate"` } },
  );
}

export const GET = gone;
export const POST = gone;
