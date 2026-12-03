import type { ModuleRegistry } from "@/core/nav/types";

// Booking link and Appointments add-on (Phase 3 section 9; DL-1440 to DL-1469). No new permission
// keys: the company switches are the Owner's, a branch's link and slots need "Manage settings",
// the calendar needs "View the job queue", and a job's slot follows the job's own rights. The
// settings screen sits on the Settings page under Orders and jobs.
const registry: ModuleRegistry = {
  module: "booking",
  nav: [
    {
      id: "booking",
      labelKey: "booking.nav.group",
      items: [
        {
          id: "appointments",
          labelKey: "booking.nav.calendar",
          href: "/appointments",
          icon: "calendar",
          permission: "jobs.view_queue",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "booking-settings",
          labelKey: "booking.nav.settings",
          href: "/settings/booking-link",
          icon: "settings",
          permission: "access.manage_settings",
          section: "orders",
          descriptionKey: "booking.nav.settingsDesc",
        },
      ],
    },
  ],
  permissions: [],
};

export default registry;
