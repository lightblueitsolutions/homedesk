import type { ModuleRegistry } from "@/core/nav/types";

// Leads & Follow-ups (Phase 2 section 4, Module 10). My leads and the Follow-up list for people
// who work leads; All leads and Import for people who import and assign them (BM and OW). The
// pages and the database check every permission again (the desk also reaches the Follow-up list
// for deferred first entries).
const registry: ModuleRegistry = {
  module: "leads",
  nav: [
    {
      id: "workspace",
      labelKey: "shell.nav.groupWorkspace",
      items: [
        {
          id: "leads-follow-ups",
          labelKey: "leads.nav.followUps",
          href: "/follow-ups",
          icon: "clock",
          permission: "leads.work_own",
          // The desk works its deferred first entries here (P2-039).
          alsoPermissions: ["jobs.view_queue"],
        },
        {
          id: "leads-mine",
          labelKey: "leads.nav.mine",
          href: "/leads",
          icon: "users",
          permission: "leads.work_own",
        },
        {
          id: "leads-all",
          labelKey: "leads.nav.all",
          href: "/leads/all",
          icon: "filter",
          permission: "leads.import_assign",
        },
      ],
    },
  ],
  permissions: ["leads.work_own", "leads.import_assign"],
};

export default registry;
