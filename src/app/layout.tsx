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
import "@/core/ui/touch-and-sheets.css";
import { EARLY_INPUT_SCRIPT } from "@/core/ui/early-input";
import { EarlyInputKeeper } from "@/core/ui/EarlyInputKeeper";
// Floating messages for every screen (standard 8.1 section 25): over the page, never pushing it.
import { Toaster } from "@/core/ui/toast";
import { dmSans, inter } from "./fonts";

export const metadata: Metadata = {
  title: t("shell.product.name"),
  applicationName: t("shell.product.name"),
  appleWebApp: { capable: true, title: t("shell.product.name"), statusBarStyle: "default" },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  viewportFit: "cover",
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en" className={`${inter.variable} ${dmSans.variable}`}>
      <body>
        {/* Keeps what is typed while the page is still starting up (DL-3000). First in <body> so it
            runs before any box can be reached. */}
        <script dangerouslySetInnerHTML={{ __html: EARLY_INPUT_SCRIPT }} />
        {children}
        <EarlyInputKeeper />
        <Toaster />
      </body>
    </html>
  );
}
