import type { ModuleRegistry } from "@/core/nav/types";

// The screen lives under the settings area (/settings/payment-modes); the settings module owns
// the settings menu, so this module adds no menu entry of its own.
const registry: ModuleRegistry = {
  module: "paymentModes",
  nav: [],
  permissions: ["access.manage_settings"],
};

export default registry;
