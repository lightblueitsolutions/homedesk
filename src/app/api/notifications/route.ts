import { after } from "next/server";
import { getAccess } from "@/core/auth/access";
import { readRequest, reply, isUuid } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import { getFormats } from "@/core/regional/server";
import { releaseDueAnnouncements } from "@/modules/announcements/server/release";
import { deliverDueAlerts } from "@/modules/messaging/server/dispatch";
import { companyText, loadCompanyAlerts } from "@/modules/messaging/server/company-texts";
import { withLeadSounds } from "@/modules/messaging/server/data";
import { ALERT_EVENTS } from "@/modules/messaging/model";
import { afterWorkDue } from "@/modules/messaging/server/after-throttle";

// The bell (Phase 1 section 11.4): the person's last 50 notifications and the unread count, read
// as the person (row level security: their own only). Each open HomeDesk screen asks every 20
// seconds (30 in a hidden tab); after answering, the server also sends this company's pushes that are due, so a pending
// lead reaches phones within seconds while anyone is working (DL-133). That after-work runs at most
// once every 15 seconds per company on each server, not once per open screen (DL-2831).

export async function GET() {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return reply({ error: "signed_out" }, 401);
  const db = await userClient();
  const [list, unread, company, formats] = await Promise.all([
    db
      .from("notifications")
      .select("id, event_key, params, link_path, created_at, read_at, record_id")
      .order("created_at", { ascending: false })
      .limit(50),
    db.from("notifications").select("id", { count: "exact", head: true }).is("read_at", null),
    // The company's own in-app texts (standard 6.1 §11.4), kept for a minute per server.
    loadCompanyAlerts(db, me.tenantId),
    getFormats(me.tenantId),
  ]);
  if (list.error) return reply({ error: "unavailable" }, 503);
  const tenantId = me.tenantId;
  if (afterWorkDue(tenantId))
    after(async () => {
      // A scheduled announcement gets its bell notices when its start time has come.
      await releaseDueAnnouncements(tenantId);
      await deliverDueAlerts(tenantId);
    });
  // Pending lead notices carry their workspace's sound (DL-175); record ids stay on the server.
  const items = (await withLeadSounds(db, list.data ?? [], ALERT_EVENTS)).map((i) => {
    const out: Record<string, unknown> = { ...i };
    delete out.record_id;
    const own = companyText(
      company.texts,
      i as { event_key: string; params: Record<string, unknown> },
      formats,
      me.words,
    );
    if (own) out.custom_text = own;
    return out;
  });
  return reply({ items, unread: unread.count ?? 0 });
}

// Marks notifications read: the given ones, or all. Only the read time can change, and only on
// the person's own notifications (column right, row level security and a guard in the database).
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const me = await getAccess();
  if (!me || me.kind !== "staff") return reply({ error: "signed_out" }, 401);
  const db = await userClient();
  const now = new Date().toISOString();
  if (r.body.all === true) {
    const { error } = await db.from("notifications").update({ read_at: now }).is("read_at", null);
    return error ? reply({ error: "unavailable" }, 503) : reply({ ok: true });
  }
  const ids = r.body.ids;
  if (!Array.isArray(ids) || ids.length === 0 || ids.length > 50 || !ids.every(isUuid))
    return reply({ error: "bad_request" }, 400);
  const { error } = await db
    .from("notifications")
    .update({ read_at: now })
    .in("id", ids)
    .is("read_at", null);
  return error ? reply({ error: "unavailable" }, 503) : reply({ ok: true });
}
