import { NextResponse, type NextRequest } from "next/server";
import { getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { newRequestKey } from "@/core/idempotency/key";
import { keyedRpc } from "@/core/idempotency/server";
import { t } from "@/core/i18n";
import { activityArgs, activityText, csvCell, filtersFrom } from "@/modules/ai-assistant/lib/view";
import type { AiActivityRow } from "@/modules/ai-assistant/lib/view";
import { getFormats } from "@/core/regional/server";
import { dayIn } from "@/core/regional/days";

/**
 * CSV export of the company's AI Activity (standard 6.1 §22.7), under the activity log download
 * permission. The database checks ai_assistant.view and the download permission, and logs the
 * download itself.
 */
export async function GET(req: NextRequest) {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return new NextResponse(null, { status: 401 });
  const db = await userClient();
  const f = filtersFrom(Object.fromEntries(req.nextUrl.searchParams.entries()));
  const { data, error } = await db.rpc("ai_activity", activityArgs(true, f, 1000));
  if (error) return new NextResponse(null, { status: 403 });
  const rows = (data ?? []) as AiActivityRow[];
  const logged = await keyedRpc(
    db,
    "ai_activity_exported",
    { p_rows: rows.length },
    newRequestKey(),
  );
  if (logged.error) return new NextResponse(null, { status: 403 });
  const formats = await getFormats(me.tenantId);
  const changed = t("aiAssistant.activity.changed");
  const viewed = t("aiAssistant.activity.viewed");
  const lines = [
    t("aiAssistant.activity.csvHead"),
    ...rows.map((r) =>
      [
        formats.dateTime(r.at, { seconds: true }),
        r.user_name,
        r.role_name,
        r.ai_app,
        activityText(r),
        r.changed ? changed : viewed,
        r.link,
        r.result,
      ]
        .map(csvCell)
        .join(","),
    ),
  ];
  return new NextResponse(`﻿${lines.join("\n")}`, {
    headers: {
      "content-type": "text/csv; charset=utf-8",
      "content-disposition": `attachment; filename="ai-activity-${dayIn(formats.settings.timeZone)}.csv"`,
      "cache-control": "no-store",
    },
  });
}
