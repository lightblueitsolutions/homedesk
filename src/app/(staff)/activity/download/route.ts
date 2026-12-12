import { headers } from "next/headers";
import { NextResponse } from "next/server";
import { can, getAccess } from "@/core/auth/access";
import { t, withWords } from "@/core/i18n";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import {
  EXPORT_MAX_ROWS,
  exportHeader,
  exportLine,
  parseActivityFilters,
  type ExportRow,
} from "@/modules/access/activity-model";

const PAGE = 200;

/**
 * Download of the activity log (standard 10.3): the database checks the person may download
 * (Owner, or "View activity log" plus "Download activity log") and records the download with its
 * filters first. The rows are then read as the person, through the same row level security as the
 * screen, so the file holds exactly what they may see. At most EXPORT_MAX_ROWS rows. Never cached.
 */
export async function GET(request: Request) {
  // Only from a HomeDesk page: a link on another website cannot start a download (review N5).
  const site = request.headers.get("sec-fetch-site");
  if (site && site !== "same-origin" && site !== "none")
    return NextResponse.json({ error: "not_allowed" }, { status: 403 });
  const url = new URL(request.url);
  const q = parseActivityFilters(Object.fromEntries(url.searchParams));
  q.before = null;
  q.beforeId = null;

  const me = await getAccess();
  const sessionId = me && me.kind === "staff" ? await currentSessionId() : null;
  if (!sessionId || !me || me.kind !== "staff")
    return NextResponse.json({ error: "not_signed_in" }, { status: 401 });
  // Checked here and again in the database (review S5).
  if (
    !me.isOwner &&
    !(can(me, "access.view_activity_log") && can(me, "access.export_activity_log"))
  )
    return NextResponse.json({ error: "not_allowed" }, { status: 403 });

  const { data: begun, error } = await serverKeyClient().rpc("activity_export_begin", {
    p_session_id: sessionId,
    p_ip: visitorIp(await headers()),
    p_filters: {
      who: q.staffId,
      type: q.recordType,
      record: q.recordId,
      action: q.action,
      from: q.from,
      to: q.to,
      branch: q.branchId,
      module: q.module,
      about: q.aboutStaffId,
    },
  });
  if (error) {
    return NextResponse.json(
      { error: error.code === "42501" ? "not_allowed" : "failed" },
      { status: error.code === "42501" ? 403 : 500 },
    );
  }
  const timeZone = (begun as { time_zone?: string } | null)?.time_zone ?? "UTC";

  const db = await userClient();
  const [{ data: names }, { data: branches }] = await Promise.all([
    db.from("staff_profiles").select("id, full_name"),
    db.from("branches").select("id, name"),
  ]);
  const nameOf = new Map(
    ((names ?? []) as Array<{ id: string; full_name: string }>).map((n) => [n.id, n.full_name]),
  );
  const branchOf = new Map(
    ((branches ?? []) as Array<{ id: string; name: string }>).map((b) => [b.id, b.name]),
  );
  const stamp = new Intl.DateTimeFormat("en-CA", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hour12: false,
  });
  const when = (iso: string) => stamp.format(new Date(iso)).replace(",", "");

  const lines: string[] = [withWords(me.words, () => exportHeader())];
  let before: { at: string; id: string } | null = null;
  for (let read = 0; read < EXPORT_MAX_ROWS; read += PAGE) {
    const { data, error: pageError } = await db.rpc("activity_log_page", {
      p_staff_id: q.staffId,
      p_record_type: q.recordType,
      p_record_id: q.recordId,
      p_action: q.action,
      p_from: q.from,
      p_to: q.to,
      p_before: before?.at ?? null,
      p_before_id: before?.id ?? null,
      p_limit: PAGE,
      p_branch_id: q.branchId,
      p_module: q.module,
      p_about_staff_id: q.aboutStaffId,
    });
    if (pageError) return NextResponse.json({ error: "failed" }, { status: 500 });
    const rows = (data ?? []) as Array<ExportRow & { id: string }>;
    for (const r of rows) {
      lines.push(
        withWords(me.words, () =>
          exportLine(r, {
            when,
            nameOf: (id) => nameOf.get(id),
            branchOf: (id) => branchOf.get(id),
          }),
        ),
      );
    }
    const last = rows[rows.length - 1];
    if (rows.length < PAGE || !last) break;
    before = { at: last.created_at, id: last.id };
  }

  const day = when(new Date().toISOString()).slice(0, 10);
  return new NextResponse(`﻿${lines.join("\r\n")}\r\n`, {
    headers: {
      "content-type": "text/csv; charset=utf-8",
      "content-disposition": `attachment; filename="homedesk-${t("audit.download.fileName")}-${day}.csv"`,
      "cache-control": "no-store",
    },
  });
}
