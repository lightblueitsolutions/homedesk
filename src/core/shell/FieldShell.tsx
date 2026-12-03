"use client";

import type { ReactNode } from "react";
import Image from "next/image";
import { t } from "@/core/i18n";
import Link from "next/link";
import { BackButton } from "./BackButton";
import { RefreshButton } from "./RefreshButton";
import { UpdateBanner } from "./UpdateBanner";
import "./shell.css";

/**
 * The delivery module's frame: phone-first, one column, no left menu and no clock.
 * `bottom` is the single main action, pinned where a thumb reaches it.
 */
export function FieldShell({
  children,
  bottom,
  account,
  homeHref = "/field",
}: {
  children: ReactNode;
  bottom?: ReactNode;
  account?: ReactNode;
  /** The person's own landing page: where the logo and a Back with no history go. */
  homeHref?: string;
}) {
  return (
    <div className="field">
      <UpdateBanner />
      <header className="field-top">
        <span className="field-top__start">
          <BackButton fallbackHref={homeHref} />
          <Link href={homeHref} aria-label={t("shell.topbar.logoHome")}>
            <Image
              src="/brand/homedesk-mark.svg"
              alt={t("shell.product.name")}
              width={32}
              height={32}
            />
          </Link>
        </span>
        <span className="field-top__end">
          <RefreshButton />
          {account}
        </span>
      </header>
      <main id="main" className="field-content">
        {children}
      </main>
      {bottom ? <div className="field-bottom">{bottom}</div> : null}
    </div>
  );
}
