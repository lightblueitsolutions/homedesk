import type { ModuleRegistry } from "@/core/nav/types";

// The company admin screens (Phase 1 section 4.1 and 13): staff, roles, branches, company
// settings and the activity log. Each page checks the permission again on the server; the
// database checks every change a third time.
const registry: ModuleRegistry = {
  module: "access",
  nav: [
    {
      id: "company",
      labelKey: "access.admin.nav.group",
      items: [
        {
          id: "company-staff",
          labelKey: "access.admin.nav.staff",
          href: "/staff",
          icon: "users",
          permission: "access.manage_staff",
        },
        {
          id: "company-branches",
          labelKey: "access.admin.nav.branches",
          href: "/branches",
          icon: "grid",
          permission: "access.manage_staff",
          // Standard 3.4: a role may be allowed to give a branch its own formats only.
          alsoPermissions: ["access.branch_formats"],
        },
        {
          id: "company-activity",
          labelKey: "access.admin.nav.activity",
          href: "/activity",
          icon: "receipt",
          permission: "access.view_activity_log",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-company",
          labelKey: "access.admin.nav.company",
          href: "/settings/company",
          icon: "settings",
          permission: "access.manage_settings",
        },
        {
          // Standard 6.1 §5.3/§5.5/§8 (DL-3140): sign-out rules, mobile sign-in and devices.
          id: "settings-sign-in",
          labelKey: "access.signInRules.nav",
          href: "/settings/sign-in",
          icon: "clock",
          section: "company",
          descriptionKey: "access.signInRules.navDesc",
          // Super Admin only: the database answers and changes these for the Super Admin alone.
          ownerOnly: true,
        },
      ],
    },
  ],
  permissions: [
    "access.manage_staff",
    "access.view_activity_log",
    "access.manage_settings",
    "access.branch_formats",
  ],
};

export default registry;
