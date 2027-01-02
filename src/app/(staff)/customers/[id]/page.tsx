import Link from "next/link";
import { t } from "@/core/i18n";
import { loadReportOptions } from "@/modules/reports/server/data";
import { whatsAppDigits } from "@/core/phone";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { moduleOn } from "@/core/auth/company-plan";
import { Customer360 } from "@/modules/customers/components/Customer360";
import { PayLaterCard } from "@/modules/money/components/PayLater";
import { isUuid, type PayLaterCustomer } from "@/modules/money/model";
import { loadMoneySettings } from "@/modules/money/server/data";
import "@/modules/money/components/money.css";
import {
  openPayLaterReminder,
  recordSettlement,
  setPayLaterLimit,
  writeOffPayLater,
} from "../../money/actions";
import { FreeDeliveryCard } from "@/modules/delivery-offers/ui/FreeDeliveryCard";
import { loadCustomerOffers } from "@/modules/delivery-offers/server/data";
import { addFreeDelivery, removeFreeDelivery } from "@/modules/delivery-offers/server/actions";
import { loadPointsCustomer } from "@/modules/loyalty/server/data";
import { correctPoints, noteExpiryReminder } from "@/modules/loyalty/server/actions";
import { PointsCard } from "@/modules/loyalty/ui/PointsCard";
import { loadCustomerGifts, loadCustomerVip } from "@/modules/vouchers/server/data";
import { setVip } from "@/modules/vouchers/server/actions";
import { GiftsCard } from "@/modules/vouchers/ui/Gifts";
import { VipCard } from "@/modules/vouchers/ui/Vip";
import { loadCustomerMemberships } from "@/modules/memberships/server/data";
import {
  cancelMembershipSale,
  extendMembership,
  sellMembership,
  shareWallet,
} from "@/modules/memberships/server/actions";
import { MembershipsCard } from "@/modules/memberships/ui/MembershipsCard";
import { loadPlans } from "@/modules/recurring/server/data";
import { CustomerRecurringCard } from "@/modules/recurring/ui/CustomerRecurringCard";

export default async function CustomerPage({ params }: { params: Promise<{ id: string }> }) {
  // Checked here too, not only in the customers frame: since the frame waits inside Suspense, the
  // page must not build anything for a person without the right (review S1, DL-2830).
  await requireStaff("customers.view");
  const { id } = await params;
  // Loyalty parts (free delivery, points, VIP) are left out when the Loyalty module is off (DL-1519).
  const loyalty = isUuid(id) && (await moduleOn("loyalty"));
  return (
    <div className="app-stack">
      <Customer360 id={id} />
      {isUuid(id) ? <ReportLink customerId={id} /> : null}
      {isUuid(id) ? <RecurringSection customerId={id} /> : null}
      {isUuid(id) ? <PayLaterSection customerId={id} /> : null}
      {loyalty ? <FreeDeliverySection customerId={id} /> : null}
      {loyalty ? <PointsSection customerId={id} /> : null}
      {loyalty ? <GiftsSection customerId={id} /> : null}
      {loyalty ? <VipSection customerId={id} /> : null}
      {loyalty ? <MembershipsSection customerId={id} /> : null}
    </div>
  );
}

/** The customer's whole history as a report, for people who may open it (the database decides). */
async function ReportLink({ customerId }: { customerId: string }) {
  await requireStaff();
  if (!(await loadReportOptions(await userClient(), "customer_360"))) return null;
  return (
    <p>
      <Link href={`/reports/customer_360?c=${customerId}`} className="hd-btn hd-btn--secondary">
        {t("reports.customer.fromCustomer")}
      </Link>
    </p>
  );
}

/**
 * The customer's recurring orders (Phase 2 section 5), for whoever sees any or may make one. The
 * database answers nothing when the company has recurring orders switched off.
 */
async function RecurringSection({ customerId }: { customerId: string }) {
  const me = await requireStaff();
  const db = await userClient();
  const canManage = can(me, "jobs.manage_recurring");
  const [plans, customer] = await Promise.all([
    loadPlans(db, { customerId }),
    db.from("customers").select("status").eq("id", customerId).maybeSingle(),
  ]);
  const active = customer.data?.status === "active";
  if (!plans || (!plans.rows.length && !(canManage && active))) return null;
  return (
    <CustomerRecurringCard customerId={customerId} plans={plans} canManage={canManage && active} />
  );
}

/**
 * The Pay Later card (Phase 2 section 7.3), for people who may see balances (the database decides),
 * shown when Pay Later is on or the customer has any Pay Later history.
 */
async function PayLaterSection({ customerId }: { customerId: string }) {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, res] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("pay_later_customer", { p_customer_id: customerId }),
  ]);
  const data = (res.data as PayLaterCustomer | null) ?? null;
  if (!data || (!data.is_on && Number(data.balance) === 0 && data.entries.length === 0))
    return null;
  return (
    <PayLaterCard
      data={data}
      currency={settings.currency}
      serverNow={new Date().toISOString()}
      actions={{
        setLimit: setPayLaterLimit,
        settle: recordSettlement,
        writeOff: writeOffPayLater,
        remind: openPayLaterReminder,
      }}
    />
  );
}

/**
 * Free delivery (Phase 3 section 8.1): shown when the customer has any, or to people who may give
 * it (the database decides what this person sees).
 */
async function FreeDeliverySection({ customerId }: { customerId: string }) {
  await requireStaff();
  const db = await userClient();
  const data = await loadCustomerOffers(db, customerId);
  if (!data || (!data.can_manage && data.entitlements.length === 0)) return null;
  return (
    <FreeDeliveryCard
      customerId={customerId}
      data={data}
      actions={{ add: addFreeDelivery, remove: removeFreeDelivery }}
    />
  );
}

/**
 * The loyalty points card (Phase 3 section 4.2), for people who read loyalty (the database decides),
 * shown when loyalty is on or the customer has any points history.
 */
async function PointsSection({ customerId }: { customerId: string }) {
  const me = await requireStaff();
  const db = await userClient();
  const [data, loyalty, customer] = await Promise.all([
    loadPointsCustomer(db, customerId),
    db.from("loyalty_settings").select("is_loyalty_on").eq("tenant_id", me.tenantId).maybeSingle(),
    db.from("customers").select("mobile").eq("id", customerId).maybeSingle(),
  ]);
  if (!data) return null;
  if (!loyalty.data?.is_loyalty_on && data.entries.length === 0) return null;
  const mobile = (customer.data?.mobile as string | null | undefined) ?? null;
  const { data: tenant } = await db
    .from("tenant_settings")
    .select("phone_country_code")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  const code = String(tenant?.phone_country_code ?? "").replace(/\D/g, "");
  return (
    <PointsCard
      customerId={customerId}
      data={data}
      whatsAppMobile={whatsAppDigits(mobile, code)}
      correct={can(me, "loyalty.manage_settings") ? correctPoints : null}
      remind={noteExpiryReminder}
    />
  );
}

/** Vouchers the customer was given and can still use (DL-6419), for people who read loyalty. */
async function GiftsSection({ customerId }: { customerId: string }) {
  const me = await requireStaff();
  const db = await userClient();
  const [gifts, settings, customer] = await Promise.all([
    loadCustomerGifts(db, customerId),
    loadMoneySettings(db, me.tenantId),
    db.from("customers").select("mobile").eq("id", customerId).maybeSingle(),
  ]);
  return (
    <GiftsCard
      gifts={gifts}
      currency={settings.currency}
      whatsApp={whatsAppDigits(customer.data?.mobile as string | null | undefined)}
    />
  );
}

/** VIP and VIP since on Customer 360 (Phase 3 section 5.3); the switch for people with "Set VIP". */
async function VipSection({ customerId }: { customerId: string }) {
  const me = await requireStaff();
  const db = await userClient();
  const vip = await loadCustomerVip(db, customerId);
  if (!vip) return null;
  return (
    <VipCard
      customerId={customerId}
      isVip={vip.is_vip}
      vipSince={vip.vip_since}
      setVip={can(me, "customers.set_vip") ? setVip : null}
    />
  );
}

/**
 * Memberships and prepaid balance (Phase 3 section 6.2), for people who read loyalty (the database
 * decides). Shown when the company has packages or the customer has bought one.
 */
async function MembershipsSection({ customerId }: { customerId: string }) {
  const me = await requireStaff();
  const db = await userClient();
  const [data, settings] = await Promise.all([
    loadCustomerMemberships(db, customerId),
    loadMoneySettings(db, me.tenantId),
  ]);
  if (!data) return null;
  if (data.memberships.length === 0 && data.packages.length === 0 && data.prepaid_balance === 0)
    return null;
  return (
    <MembershipsCard
      customerId={customerId}
      data={data}
      currency={settings.currency}
      actions={{
        sell: data.may_sell ? sellMembership : null,
        extend: data.may_extend ? extendMembership : null,
        cancelSale: data.may_cancel ? cancelMembershipSale : null,
        share: shareWallet,
      }}
    />
  );
}
