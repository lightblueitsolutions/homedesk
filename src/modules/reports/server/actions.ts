"use server";

import { headers } from "next/headers";
import { after } from "next/server";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import { readAnswer } from "@/core/auth/link-read";
import { keyedDoor } from "@/core/idempotency/server";
import {
  cleanFilters,
  errorFrom,
  fileName,
  fileTitle,
  isFileFormat,
  isUuid,
  type Answer,
  type FileFormat,
  type ReportFile,
  type ReportFilters,
  type ReportPage,
} from "../model";
import { loadFiles, loadWords } from "./data";
import { makeReportFile, REPORT_FILES } from "./make";

// Server actions of the Reports page. What a person may see, download, keep or change is decided by
// ONE server-only database door (reports_action) that acts as their live sign-in; the checks here only
// keep nonsense away from it.

const asRecord = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;

async function door<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey: unknown,
): Promise<Answer<T>> {
  const me = await getAccess();
  const sessionId = me?.kind === "staff" ? await currentSessionId() : null;
  if (!sessionId) return { ok: false, error: "not_signed_in" };
  const { data, error } = await keyedDoor(
    "reports_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey,
  );
  return error ? { ok: false, error: errorFrom(error) } : { ok: true, data: data as T };
}

/**
 * Asks for a file of a report. The answer comes at once; the file is made after it, by this same
 * run of the server, and by the every-minute run when that did not finish.
 */
export async function askFile(
  input: { key: string; format: FileFormat; filters: ReportFilters; savedId?: string },
  requestKey: string,
): Promise<Answer<{ id: string }>> {
  const r = asRecord(input);
  const filters = cleanFilters(r?.filters);
  if (
    !r ||
    !filters ||
    typeof r.key !== "string" ||
    !/^[a-z0-9_]{1,60}$/.test(r.key) ||
    !isFileFormat(r.format)
  )
    return { ok: false, error: "value_invalid" };
  if (r.key === "own_report" && !isUuid(r.savedId)) return { ok: false, error: "value_invalid" };
  const asked = await door<{ id: string }>(
    "download",
    {
      key: r.key,
      format: r.format,
      filters: r.key === "own_report" ? { ...filters, saved_report_id: r.savedId } : filters,
    },
    requestKey,
  );
  if (asked.ok) {
    const { id } = asked.data;
    after(async () => {
      await makeReportFile(serverKeyClient(), id);
    });
  }
  return asked;
}

/** The person's own files of the last seven days. */
export async function myFiles(): Promise<ReportFile[]> {
  const me = await getAccess();
  return me?.kind === "staff" ? loadFiles(await userClient()) : [];
}

/**
 * Opens a file that is ready: checked again against what the person may see now, written in the
 * activity log, and answered with an address that works for one minute.
 */
export async function openFile(
  input: { id: string; name?: string | null },
  requestKey: string,
): Promise<Answer<{ url: string }>> {
  const r = asRecord(input);
  if (!r || !isUuid(r.id)) return { ok: false, error: "value_invalid" };
  const me = await getAccess();
  if (me?.kind !== "staff") return { ok: false, error: "not_signed_in" };
  const opened = await door<{
    path: string;
    report: string;
    format: string;
    from: string;
    to: string;
  }>("open_file", { id: r.id }, requestKey);
  if (!opened.ok) return opened;
  const { path, report, format, from, to } = opened.data;
  const words = await loadWords(await userClient(), me.tenantId);
  const title = fileTitle(report, typeof r.name === "string" ? r.name.slice(0, 80) : null, words);
  const { data, error } = await serverKeyClient()
    .storage.from(REPORT_FILES)
    .createSignedUrl(path, 60, { download: fileName(title, from, to, format) });
  return error || !data
    ? { ok: false, error: "failed" }
    : { ok: true, data: { url: data.signedUrl } };
}

/**
 * People matching a name or a number, for the report about one of them. The search of the customer
 * pages itself: it applies the person's customer rights and hides numbers the way those pages do.
 */
export async function findPeople(
  q: string,
): Promise<{ id: string; name: string | null; phone: string | null }[]> {
  const me = await getAccess();
  if (me?.kind !== "staff" || typeof q !== "string") return [];
  const term = q.trim().slice(0, 40);
  if (term.length < 3) return [];
  type Row = { id: string; name: string | null; mobile: string | null; status: string };
  const rows = readAnswer<Row[]>(
    "find_customers",
    await (await userClient()).rpc("find_customers", { p_query: term, p_limit: 8 }),
  );
  return (rows ?? [])
    .filter((r) => r.status === "active")
    .map((r) => ({ id: r.id, name: r.name, phone: r.mobile }));
}

// ---------------------------------------------------------------- own reports

export interface OwnReportInput {
  id?: string;
  base: string;
  name: string;
  columns: string[];
  filters: ReportFilters;
  shared_role_ids: string[];
}

export async function saveOwnReport(
  input: OwnReportInput,
  requestKey: string,
): Promise<Answer<{ id: string }>> {
  const r = asRecord(input);
  const filters = cleanFilters(r?.filters);
  if (!r || !filters || !validColumns(r.base, r.columns) || (r.id !== undefined && !isUuid(r.id)))
    return { ok: false, error: "value_invalid" };
  if (typeof r.name !== "string" || r.name.length > 200)
    return { ok: false, error: "name_invalid" };
  if (!Array.isArray(r.shared_role_ids) || !r.shared_role_ids.every(isUuid))
    return { ok: false, error: "value_invalid" };
  return door(
    "save_own",
    {
      id: r.id,
      base: r.base,
      name: r.name,
      columns: r.columns,
      filters,
      shared_role_ids: r.shared_role_ids,
    },
    requestKey,
  );
}

export async function removeOwnReport(id: string, requestKey: string): Promise<Answer<unknown>> {
  return isUuid(id)
    ? door("remove_own", { id }, requestKey)
    : { ok: false, error: "value_invalid" };
}

/** The first rows of a report that is being made. A read as the signed-in person; nothing is kept. */
export async function previewOwnReport(input: {
  base: string;
  columns: string[];
  filters: ReportFilters;
}): Promise<ReportPage | null> {
  const r = asRecord(input);
  const filters = cleanFilters(r?.filters);
  if (!r || !filters || !validColumns(r.base, r.columns)) return null;
  const me = await getAccess();
  if (me?.kind !== "staff") return null;
  const { data, error } = await (
    await userClient()
  ).rpc("own_report_preview", {
    p_base: r.base,
    p_columns: r.columns,
    p_filters: filters,
    p_page: 1,
    p_size: 10,
  });
  return error ? null : (data as ReportPage | null);
}

function validColumns(base: unknown, columns: unknown): boolean {
  return (
    typeof base === "string" &&
    /^[a-z_]{1,40}$/.test(base) &&
    Array.isArray(columns) &&
    columns.length > 0 &&
    columns.length <= 40 &&
    columns.every((c) => typeof c === "string" && /^[a-z0-9_]{1,40}$/.test(c))
  );
}
