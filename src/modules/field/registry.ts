import type { ModuleRegistry } from "@/core/nav/types";

// The field module adds no menu items (the shell already has "Field work") and no new permission
// keys: dispatch uses jobs.dispatch, field actions use the job's own team (Phase 1 section 8).
const registry: ModuleRegistry = {
  module: "field",
  nav: [],
  permissions: [],
};

export default registry;
