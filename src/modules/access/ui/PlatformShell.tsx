"use client";

import type { ReactNode } from "react";
import Image from "next/image";
import { t } from "@/core/i18n";
import { Clock } from "@/core/shell/Clock";
import { RefreshButton } from "@/core/shell/RefreshButton";
import { UpdateBanner } from "@/core/shell/UpdateBanner";
import "@/core/shell/shell.css";
import "./platform.css";

/** The super admin screens: a plain top bar (no tenant menu), then the page. */
export function PlatformShell({
  children,
  account,
  nav,
}: {
  children: ReactNode;
  account: ReactNode;
  /** The console's own links (Tenants, Plans, Platform users, SMS texts) for the signed-in role. */
  nav?: ReactNode;
}) {
  return (
    <div className="platform">
      <a className="app-skip" href="#main">
        {t("shell.nav.skipToContent")}
      </a>
      <header className="platform-top">
        <a className="platform-brand" href="/platform">
          <Image src="/brand/homedesk-mark.svg" alt="" width={24} height={24} />
          <span>{t("shell.product.name")}</span>
          <span className="platform-brand__tag">{t("platform.title")}</span>
        </a>
        <span className="platform-top__end">
          <Clock />
          <RefreshButton />
          {account}
        </span>
      </header>
      {nav}
      <UpdateBanner />
      <main id="main" className="platform-main">
        {children}
      </main>
    </div>
  );
}
