import type { MetadataRoute } from "next";
import { t } from "@/core/i18n";

export default function manifest(): MetadataRoute.Manifest {
  return {
    name: t("shell.product.name"),
    short_name: t("shell.product.name"),
    start_url: "/",
    display: "standalone",
    background_color: "#f4f7f6",
    theme_color: "#0e1a17",
    icons: [{ src: "/brand/homedesk-mark.svg", sizes: "any", type: "image/svg+xml" }],
  };
}
