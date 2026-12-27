import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { readAnswer } from "@/core/auth/link-read";
import { ReceiveCashScreen } from "@/modules/money/components/ReceiveCashScreen";
import { loadMoneyBranches, loadMoneySettings } from "@/modules/money/server/data";
import type { ReceiveList } from "@/modules/money/model";
import {
  cancelHandover,
  loadAttempt,
  loadHolderDetail,
  loadReceiveList,
  receiveLeftStaff,
  recordDriverHandover,
  startHandover,
} from "../actions";

export const metadata: Metadata = {
  title: `${t("money.receive.title")} · ${t("shell.product.name")}`,
};

/** Desk: receive cash from field staff and external drivers. The database decides who may. */
export default async function ReceiveCashPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, branches] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    loadMoneyBranches(db),
  ]);
  const first = branches.find((b) => b.can_receive) ?? null;
  let list: ReceiveList | null = null;
  if (first) {
    list = readAnswer<ReceiveList>(
      "money_receive_list",
      await db.rpc("money_receive_list", { p_branch_id: first.id }),
    );
  }
  return (
    <ReceiveCashScreen
      branches={branches}
      initialBranchId={first?.id ?? ""}
      initialList={list}
      currency={settings.currency}
      actions={{
        list: loadReceiveList,
        detail: loadHolderDetail,
        start: startHandover,
        attempt: loadAttempt,
        cancel: cancelHandover,
        driver: recordDriverHandover,
        left: receiveLeftStaff,
      }}
    />
  );
}
