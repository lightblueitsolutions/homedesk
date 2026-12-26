import { headers } from "next/headers";
import { NextResponse } from "next/server";
import { getAccess } from "@/core/auth/access";
import { withWords } from "@/core/i18n";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import {
  campaignsCsv,
  csvFileName,
  isReportKey,
  parseFilters,
  pointsCsv,
  vouchersCsv,
} from "@/modules/campaign-reports/model";
import {
  loadCampaignsReport,
  loadPointsReport,
  loadVouchersReport,
} from "@/modules/campaign-reports/server/data";
import { getFormats } from "@/core/regional/server";

/**
 * CSV download of one report (Phase 2 section 11.8 rules, DL-1495): the database checks "Export data"
 * and writes the activity log entry first; only then is the file built, from the same read the
 * screen uses, so the file holds exactly the figures the person may see. Never cached.
 */
export async function GET(request: Request) {
  const url = new URL(request.url);
  const key = url.searchParams.get("report");
  if (!isReportKey(key)) return NextResponse.json({ error: "value_invalid" }, { status: 400 });
  const filters = parseFilters({
    from: url.searchParams.get("from"),
    to: url.searchParams.get("to"),
    b: url.searchParams.get("b"),
  });

  const me = await getAccess();
  const sessionId = me && me.kind === "staff" ? await currentSessionId() : null;
  if (!sessionId || !me || me.kind !== "staff")
    return NextResponse.json({ error: "not_signed_in" }, { status: 401 });

  const db = await userClient();
  const formats = await getFormats(me.tenantId, filters.branchId);
  const built =
    key === "points"
      ? await loadPointsReport(db, filters).then(
          (r) => r && { r, body: withWords(me.words, () => pointsCsv(r, formats)) },
        )
      : key === "vouchers"
        ? await loadVouchersReport(db, filters).then(
            (r) => r && { r, body: withWords(me.words, () => vouchersCsv(r, formats)) },
          )
        : await loadCampaignsReport(db, filters).then(
            (r) => r && { r, body: withWords(me.words, () => campaignsCsv(r, formats)) },
          );
  if (!built) return NextResponse.json({ error: "not_allowed" }, { status: 403 });

  // Log just before sending, only for a file that exists (review of PR 70, S2). The database
  // refuses a person without "Export data" or a location they may not see.
  const { error } = await serverKeyClient().rpc("report_export_log", {
    p_session_id: sessionId,
    p_ip: visitorIp(await headers()),
    p_report_key: key,
    p_filters: { from: built.r.from, to: built.r.to, branch_id: filters.branchId },
  });
  if (error) {
    return NextResponse.json(
      { error: error.code === "42501" ? "not_allowed" : "failed" },
      { status: error.code === "42501" ? 403 : 500 },
    );
  }

  return new NextResponse(`﻿${built.body}`, {
    headers: {
      "content-type": "text/csv; charset=utf-8",
      "content-disposition": `attachment; filename="${csvFileName(key, built.r.from, built.r.to)}"`,
      "cache-control": "no-store",
    },
  });
}
