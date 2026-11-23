import type { ModuleRegistry } from "@/core/nav/types";

// The company admin screens (Phase 1 section 4.1 and 13): staff, roles, branches, company
// settings and the activity log. Staff, roles, branches and company settings sit on the Settings
// page (group "settings"); only the activity log stays in the left menu. Each page checks the permission again on the server; the
// database checks every change a third time.
const registry: ModuleRegistry = {
  module: "access",
  nav: [
    {
      id: "company",
      labelKey: "access.admin.nav.group",
      items: [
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
          section: "company",
          descriptionKey: "settings.home.items.companyDesc",
          href: "/settings/company",
          icon: "settings",
          permission: "access.manage_settings",
        },
        {
          id: "company-branches",
          labelKey: "access.admin.nav.branches",
          section: "company",
          descriptionKey: "settings.home.items.branchesDesc",
          href: "/branches",
          icon: "pin",
          permission: "access.manage_staff",
        },
        {
          id: "company-staff",
          labelKey: "access.admin.nav.staff",
          section: "company",
          descriptionKey: "settings.home.items.staffDesc",
          href: "/staff",
          icon: "users",
          permission: "access.manage_staff",
        },
        {
          id: "company-roles",
          labelKey: "settings.nav.roles",
          section: "company",
          descriptionKey: "settings.home.items.rolesDesc",
          href: "/staff/roles",
          icon: "users",
          ownerOnly: true,
        },
      ],
    },
  ],
  permissions: ["access.manage_staff", "access.view_activity_log", "access.manage_settings"],
};

export default registry;
