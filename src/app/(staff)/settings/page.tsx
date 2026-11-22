import { can, requireStaff } from "@/core/auth/access";
import { redirect } from "next/navigation";

export default async function SettingsHome() {
  const me = await requireStaff();
  redirect(can(me, "access.manage_settings") ? "/settings/workspaces" : "/settings/vehicles");
}
