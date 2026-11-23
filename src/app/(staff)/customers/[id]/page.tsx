import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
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

export default async function CustomerPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  return (
    <div className="app-stack">
      <Customer360 id={id} />
      {isUuid(id) ? <PayLaterSection customerId={id} /> : null}
    </div>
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
      timeZone={settings.timeZone}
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
