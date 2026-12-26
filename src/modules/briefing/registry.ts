import type { ModuleRegistry } from "@/core/nav/types";

// The morning briefing (Phase 2 section 11.6). No menu line: people reach it from the alert and
// from the card on Today. The database decides who has one and which lines they see.
const registry: ModuleRegistry = { module: "briefing", nav: [] };

export default registry;
