import type { ModuleRegistry } from "@/core/nav/types";

// Android driver app (DL-4200..4219). The app wraps the field screens; it adds no menu item and no
// permission key: tracking follows the job's own team (Phase 1 section 8), checked in the database.
const registry: ModuleRegistry = {
  module: "driver-app",
  nav: [],
  permissions: [],
};

export default registry;
