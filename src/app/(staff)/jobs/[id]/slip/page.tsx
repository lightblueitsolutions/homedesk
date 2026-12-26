import type { Metadata } from "next";
import Link from "next/link";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { getFormats } from "@/core/regional/server";
import { userClient } from "@/core/auth/supabase";
import { isUuid, slipPayment } from "@/modules/jobs/model";
import { showExtraCharge } from "@/modules/jobs/extras";
import { loadExtras, loadSettings, loadSheet } from "@/modules/jobs/server/data";
import { DeliverySlip, type SlipData } from "@/modules/jobs/components/DeliverySlip";
import { PrintButton } from "@/modules/jobs/components/PrintButton";
import { slipMapLink } from "@/modules/locate/model";
import { loadJobLocation } from "@/modules/locate/server/data";
import { loadMoneySettings } from "@/modules/money/server/data";
import type { JobPanel } from "@/modules/money/model";
import "@/modules/jobs/components/jobs.css";

export const metadata: Metadata = {
  title: `${t("jobs.slip.title")} · ${t("shell.product.name")}`,
};

/** This site's address for the "open in HomeDesk" code: the configured one, else this request's. */
function siteOrigin(h: { get(name: string): string | null }): string {
  const configured = process.env.NEXT_PUBLIC_SITE_URL?.trim();
  if (configured) {
    try {
      return new URL(configured).origin;
    } catch {
      // fall through
    }
  }
  const host = h.get("x-forwarded-host") ?? h.get("host") ?? "localhost:3000";
  const proto = h.get("x-forwarded-proto") ?? (host.startsWith("localhost") ? "http" : "https");
  return `${proto}://${host}`;
}

/**
 * The printable delivery slip of one product delivery job (Ibrahim, 23 Nov). Whoever can open the
 * job sheet can print it; row level security decides that, as for the sheet itself.
 */
export default async function DeliverySlipPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [sheet, settings, money, panel, directory, extras] = await Promise.all([
    loadSheet(db, id),
    loadSettings(db, me.tenantId),
    loadMoneySettings(db, me.tenantId),
    db.rpc("money_job_panel", { p_job_id: id }),
    db.rpc("staff_directory"),
    loadExtras(db, id, false),
  ]);
  if (!sheet) notFound();
  // Without this a failed read would print a slip that looks as if amounts are switched off.
  if (panel.error) throw new Error(`money_job_panel: ${panel.error.code}`);
  if (sheet.workspace.type !== "product_delivery")
    return <p className="app-empty">{t("jobs.slip.onlyDelivery")}</p>;

  // The company's contact sharing switch decides whether the customer's number goes on paper
  // (review B2): when it is off, the slip gives the branch phone instead, as field_job does.
  const [sharingRow, branchRow, location] = await Promise.all([
    db
      .from("tenant_settings")
      .select("is_contact_sharing_on")
      .eq("tenant_id", me.tenantId)
      .maybeSingle(),
    db.from("branches").select("phone").eq("id", sheet.job.branch_id).maybeSingle(),
    loadJobLocation(db, id),
  ]);
  // Fail closed: when the setting cannot be read, the number stays off the slip.
  const contactShared =
    (sharingRow.data as { is_contact_sharing_on?: boolean } | null)?.is_contact_sharing_on === true;
  const officePhone = (branchRow.data as { phone?: string | null } | null)?.phone ?? null;
  const bill = (panel.data as JobPanel | null) ?? null;
  const names = new Map(
    ((directory.data ?? []) as Array<{ id: string; full_name: string }>).map((d) => [
      d.id,
      d.full_name,
    ]),
  );
  const job = sheet.job;
  const staffDriver =
    job.driver_staff_id ?? sheet.team.find((m) => m.role === "assigned")?.staff_id ?? null;
  const driver: SlipData["driver"] = sheet.external_driver
    ? { kind: "external", name: sheet.external_driver.name }
    : staffDriver
      ? { kind: "app", name: names.get(staffDriver) ?? "" }
      : null;
  const holder = sheet.customer?.name ?? "";
  const paidModes = [
    ...new Set(
      (bill?.payments ?? [])
        .filter((p) => p.kind === "advance" || p.kind === "final")
        .map((p) => p.mode_name),
    ),
  ];
  const data: SlipData = {
    jobNumber: job.job_number,
    branchName: sheet.branch_name,
    customerLabel: settings.labelSingular,
    personName: sheet.person?.name ?? holder,
    holderName: sheet.person ? holder : null,
    mobile: contactShared ? (sheet.customer?.mobile ?? null) : null,
    contactShared,
    officePhone,
    countryCode: settings.countryCode,
    address: sheet.address
      ? {
          text: sheet.address.address_text,
          landmark: sheet.address.landmark,
          pinCode: sheet.address.pin_code,
        }
      : null,
    needs: job.needs_text,
    locationKind: job.location_kind,
    locationLink: slipMapLink(location, job.location_link),
    payment: slipPayment(bill?.totals ?? null),
    paidModes,
    currency: money.currency,
    driver,
    noExtraCharge: showExtraCharge(driver?.kind === "external", extras),
    appUrl: `${siteOrigin(await headers())}/field/jobs/${job.id}`,
    printedAt: new Date(),
  };
  return (
    <div className="jobs-slip-page">
      <div className="jobs-slip-noprint jobs-actions">
        <Link href={`/jobs/${job.id}`} className="jobs-link-button jobs-link-button--quiet">
          {t("jobs.slip.back")}
        </Link>
        <PrintButton label={t("jobs.slip.print")} />
      </div>
      <p className="jobs-slip-noprint jobs-muted">{t("jobs.slip.printHint")}</p>
      <DeliverySlip s={data} formats={await getFormats(me.tenantId, job.branch_id)} />
    </div>
  );
}
