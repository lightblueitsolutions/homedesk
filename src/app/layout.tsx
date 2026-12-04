import type { Metadata, Viewport } from "next";
import type { ReactNode } from "react";
import { t } from "@/core/i18n";
import "@/core/ui/ds/tokens.css";
import "@/core/ui/ds/bundle.css";
import "./globals.css";
import "@/core/ui/brand.css";
// Group 4 screens (reports, settings, admin, sign-in, console, customer pages), same look.
import "@/core/ui/look-reports-admin.css";
// Dialogs opened from a top bar cover the whole screen (DL-2010).
import "@/core/ui/dialog-layer.css";
// The approved look (3 Dec 2026): loaded last so it only restyles.
import "@/core/ui/look.css";
import "@/core/ui/look-density.css";

export const metadata: Metadata = {
  title: t("shell.product.name"),
  applicationName: t("shell.product.name"),
  appleWebApp: { capable: true, title: t("shell.product.name"), statusBarStyle: "default" },
  icons: { icon: "/brand/homedesk-mark.svg" },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  viewportFit: "cover",
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
