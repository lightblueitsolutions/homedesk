import type { ModuleRegistry } from "@/core/nav/types";

// Staff documents (Phase 3 section 13). The list sits in the left menu for the Owner and roles with
// "View staff documents"; each person adds their own from My profile; the company's list of
// document types is on the Settings page under Company and staff. The database decides again.
const registry: ModuleRegistry = {
  module: "staff-documents",
  nav: [
    {
      id: "workspace",
      labelKey: "shell.nav.groupWorkspace",
      items: [
        {
          id: "staff-documents",
          labelKey: "staffDocuments.nav.list",
          href: "/staff-documents",
          icon: "users",
          permission: "access.view_staff_documents",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-staff-document-types",
          labelKey: "staffDocuments.nav.types",
          href: "/settings/staff-document-types",
          icon: "users",
          permission: "access.manage_settings",
          section: "company",
          descriptionKey: "staffDocuments.nav.typesDesc",
        },
      ],
    },
  ],
  permissions: ["access.view_staff_documents"],
};

export default registry;
