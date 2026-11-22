import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { PaymentModesScreen } from "@/modules/payment-modes/PaymentModesScreen";
import { MANAGE_PERMISSION } from "@/modules/payment-modes/actions";
import {
  addPaymentMode,
  deletePaymentMode,
  listPaymentModes,
  renamePaymentMode,
  setPaymentModeActive,
  setPaymentModeCashLike,
} from "./actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("paymentModes.screen.title")} · ${t("shell.product.name")}`,
};

/** Payment modes (Phase 1 section 5.5): every staff member sees them; "Manage settings" changes them. */
export default async function PaymentModesPage() {
  const me = await requireStaff();
  const modes = await listPaymentModes();
  return (
    <PaymentModesScreen
      initialModes={modes}
      canManage={can(me, MANAGE_PERMISSION)}
      actions={{
        add: addPaymentMode,
        setActive: setPaymentModeActive,
        setCashLike: setPaymentModeCashLike,
        rename: renamePaymentMode,
        remove: deletePaymentMode,
        reload: listPaymentModes,
      }}
    />
  );
}
