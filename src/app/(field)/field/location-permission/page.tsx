import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { LocationPermission } from "@/modules/driver-app/components/LocationPermission";
import "@/modules/driver-app/components/driver-app.css";

// The Android driver app's location permission screen (DL-4206). The field layout checks sign-in.
export const metadata: Metadata = {
  title: `${t("driverApp.permission.title")} · ${t("shell.product.name")}`,
};

export default function LocationPermissionPage() {
  return <LocationPermission />;
}
