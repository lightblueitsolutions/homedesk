import type { ModuleRegistry } from "@/core/nav/types";

// Driver pay (Phase 2 section 8) sits in the earnings menu. Branch managers give their drivers a
// profile from the payouts screen's link; the desk sees external drivers' pay on the payouts screen
// by its address and on the job page. The database decides what each person may see and do.
const registry: ModuleRegistry = {
  module: "driver-pay",
  nav: [
    {
      id: "earnings",
      labelKey: "earnings.nav.group",
      items: [
        {
          id: "driver-pay-profiles",
          labelKey: "driverPay.nav.profiles",
          href: "/earnings/payment-profiles",
          icon: "settings",
          permission: "earnings.manage_payment_profiles",
        },
        {
          id: "driver-pay-payouts",
          labelKey: "driverPay.nav.payouts",
          href: "/earnings/driver-payouts",
          icon: "money",
          permission: "earnings.settle_driver_payouts",
        },
      ],
    },
  ],
  permissions: ["earnings.manage_payment_profiles", "earnings.settle_driver_payouts"],
};

export default registry;
