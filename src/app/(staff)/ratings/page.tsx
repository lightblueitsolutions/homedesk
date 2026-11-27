import type { Metadata } from "next";
import Link from "next/link";
import { t } from "@/core/i18n";
import { Badge, PageHeader } from "@/core/ui";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadRatings } from "@/modules/messaging/server/data";
import { loadSettings } from "@/modules/jobs/server/data";
import "@/modules/messaging/components/messaging.css";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("messaging.ratings.title")} · ${t("shell.product.name")}`,
};

/**
 * Customer ratings. The database shows them only to the people the company's rating setting
 * allows (the Owner always), for branches they can see; everyone else sees an empty list.
 */
export default async function RatingsPage() {
  const me = await requireStaff();
  const canComplain = can(me, "jobs.manage_complaints");
  const db = await userClient();
  const [rows, settings] = await Promise.all([loadRatings(db), loadSettings(db, me.tenantId)]);
  const fmt = new Intl.DateTimeFormat("en-IN", {
    day: "2-digit",
    month: "short",
    year: "numeric",
    hour: "numeric",
    minute: "2-digit",
    hour12: true,
    timeZone: settings.timeZone,
  });
  const stars = (label: string, n: number | null) =>
    n === null ? null : `${label} ${t("messaging.panel.stars", { n })}`;
  return (
    <div className="app-stack">
      <PageHeader title={t("messaging.ratings.title")} breadcrumbs={[t("jobs.nav.group")]} />
      <p className="msg-muted">{t("messaging.ratings.intro")}</p>
      {rows.length === 0 ? (
        <p className="msg-muted">{t("messaging.ratings.empty")}</p>
      ) : (
        <ul className="msg-list">
          {rows.map((r) => (
            <li key={r.id}>
              <div className="msg-list__top">
                {r.job_number ? (
                  <Link className="jobs-number" href={`/jobs/${r.job_id}`}>
                    {r.job_number}
                  </Link>
                ) : null}
                <span>{r.branch_name}</span>
                <span className="msg-muted">{fmt.format(new Date(r.created_at))}</span>
                {r.lowest_stars <= 2 ? (
                  <Badge tone="danger">{t("messaging.ratings.low")}</Badge>
                ) : null}
              </div>
              <div className="msg-list__top msg-stars-inline">
                {[
                  stars(t("messaging.panel.ratingProduct"), r.product_stars),
                  stars(t("messaging.panel.ratingDriver"), r.driver_stars),
                  stars(t("messaging.panel.ratingService"), r.service_stars),
                ]
                  .filter(Boolean)
                  .map((s) => (
                    <span key={s}>{s}</span>
                  ))}
              </div>
              <p className="msg-muted">{r.comment ?? t("messaging.ratings.noComment")}</p>
              {r.lowest_stars <= 2 && canComplain ? (
                <Link href={`/complaints/new?rating=${r.id}`}>{t("complaints.list.new")}</Link>
              ) : null}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
