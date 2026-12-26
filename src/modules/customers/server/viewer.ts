import "server-only";
import type { StaffAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { maySetting } from "@/core/permissions/settings-access";
import { sampleCustomerLabel } from "../lib/label";
import type { Viewer } from "../types";

/** What the signed-in person may do on the customer screens (the database checks it all again). */
export async function customersViewer(me: StaffAccess): Promise<Viewer> {
  const supabase = await userClient();
  const { data } = await supabase
    .from("tenant_settings")
    .select("customer_label_singular, customer_label_plural, phone_country_code")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  const has = (key: string) => me.isOwner || key in me.permissions;
  const full = (key: string) => me.isOwner || me.permissions[key] === "full";
  return {
    staffId: me.staffId,
    isOwner: me.isOwner,
    permissions: {
      view: has("customers.view"),
      edit: full("customers.edit"),
      removeFlag: has("customers.remove_flag"),
      changeMobile: has("customers.change_mobile"),
      merge: has("customers.merge"),
      anonymise: has("customers.anonymise"),
      import: has("customers.import"),
      manageSettings: maySetting(me, "customer_flags", "manage"),
    },
    label: data
      ? { singular: data.customer_label_singular, plural: data.customer_label_plural }
      : sampleCustomerLabel,
    countryCode: data?.phone_country_code ?? "+91",
  };
}
