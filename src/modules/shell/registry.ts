import type { ModuleRegistry } from "@/core/nav/types";

const registry: ModuleRegistry = {
  module: "shell",
  nav: [
    {
      id: "workspace",
      labelKey: "shell.nav.groupWorkspace",
      items: [{ id: "home", labelKey: "shell.nav.home", href: "/", icon: "grid" }],
    },
    {
      id: "field",
      labelKey: "shell.nav.groupField",
      items: [{ id: "field", labelKey: "shell.nav.field", href: "/field", icon: "truck" }],
    },
  ],
};

export default registry;
