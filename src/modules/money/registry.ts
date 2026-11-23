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
      ],
    },
  ],
  permissions: [
    "money.record_payment",
    "money.make_correction",
    "money.receive_handover",
    "money.view_all_cash",
    "money.close_day",
  ],
};

export default registry;
