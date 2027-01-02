import { maySetting, type SettingsHolder } from "@/core/permissions/settings-access";

/**
 * Who comes into the customers area at all: people who may see customers, and people whose right is the
 * "Customer flags" screen, which stands at an address inside it. Every page in the area must ask for its
 * own right (area.test.ts holds them to it), so the second kind sees that one screen and no customer.
 */
export function mayOpenCustomersArea(who: SettingsHolder): boolean {
  return (
    who.isOwner || "customers.view" in who.permissions || maySetting(who, "customer_flags", "view")
  );
}
