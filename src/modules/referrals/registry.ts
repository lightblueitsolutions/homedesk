import type { ModuleRegistry } from "@/core/nav/types";

// Referrals and promoter pay (Phase 3 section 7; DL-1400 to DL-1412). Promoter pay sits with the
// earnings screens; the referral settings and promoters sit on the Settings page with the other
// customer settings. The menu only hides what a role cannot open; the database decides.
const registry: ModuleRegistry = {
  module: "referrals",
  nav: [
    {
      id: "earnings",
      labelKey: "earnings.nav.group",
      items: [
        {
          id: "earnings-promoter-pay",
          labelKey: "referrals.nav.pay",
          href: "/earnings/promoter-pay",
          icon: "wallet",
          permission: "earnings.approve",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-referrals",
          labelKey: "referrals.nav.settings",
          href: "/settings/referrals",
          icon: "settings",
          permission: "loyalty.manage_settings",
          section: "customers",
          descriptionKey: "referrals.settings.description",
        },
      ],
    },
  ],
  permissions: [],
};

export default registry;
