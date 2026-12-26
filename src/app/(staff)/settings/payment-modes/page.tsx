import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { maySetting } from "@/core/permissions/settings-access";
import { PaymentModesScreen } from "@/modules/payment-modes/PaymentModesScreen";
import {
  addPaymentMode,
  deletePaymentMode,
  listPaymentModes,
  renamePaymentMode,
  setPaymentModeActive,
  setPaymentModeCashLike,
} from "./actions";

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
      canManage={maySetting(me, "payment_modes", "manage")}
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
