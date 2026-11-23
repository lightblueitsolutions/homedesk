import type { ModuleRegistry } from "@/core/nav/types";

// The Today board is the workspace home ("/", in the shell's menu group). This module adds the
// daily job sheet next to it. It adds no permission key: each tile follows the existing
// permissions named in Phase 1 section 12 (DL-150).
const registry: ModuleRegistry = {
  module: "today",
  nav: [
    {
      id: "workspace",
      labelKey: "shell.nav.groupWorkspace",
      items: [
        {
          id: "today-sheet",
          labelKey: "today.nav.sheet",
          href: "/today/sheet",
          icon: "receipt",
          permission: "jobs.view_queue",
        },
      ],
    },
  ],
  permissions: [],
};

export default registry;
