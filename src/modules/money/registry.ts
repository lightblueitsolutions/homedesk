import type { ModuleRegistry } from "@/core/nav/types";

// The money menu (Phase 1 section 9.1). Branch in-charges who receive cash or close the day
// through a branch setting (no role permission) reach the same screens by their address; the
// database decides what each person may see and do.
const registry: ModuleRegistry = {
  module: "money",
  nav: [
    {
      id: "money",
      labelKey: "money.nav.group",
      items: [
        {
          id: "money-receive",
          labelKey: "money.nav.receive",
          href: "/money/receive",
          icon: "wallet",
          permission: "money.receive_handover",
        },
        {
          id: "money-statement",
          labelKey: "money.nav.statement",
          href: "/money/statement",
          icon: "receipt",
          permission: "money.receive_handover",
        },
        {
          id: "money-overview",
          labelKey: "money.nav.overview",
          href: "/money/cash",
          icon: "chart",
          permission: "money.view_all_cash",
        },
        {
          id: "money-close",
          labelKey: "money.nav.close",
          href: "/money/close",
          icon: "check",
          permission: "money.close_day",
        },
        {
          id: "money-due",
          labelKey: "money.nav.due",
          href: "/money/due",
          icon: "receipt",
          // The same two rights the database asks for (DL-5706).
          fullPermission: "money.record_payment",
          alsoPermissions: ["money.view_all_cash"],
        },
        {
          id: "money-pay-later",
          labelKey: "money.nav.payLater",
          href: "/money/pay-later",
          icon: "receipt",
          // Whoever may see Pay Later balances: customers in full, all cash, or Pay Later limits
          // (Phase 2 section 12). The database decides again on every read.
          permission: "customers.view",
        },
      ],
    },
  ],
  permissions: [
    "money.record_payment",
    "money.make_correction",
    "money.receive_handover",
    "money.view_all_cash",
    "money.close_day",
    "money.set_pay_later_limits",
  ],
};

export default registry;
