"use client";

import type { ReactNode } from "react";
import Image from "next/image";
import { t } from "@/core/i18n";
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
}: {
  children: ReactNode;
  bottom?: ReactNode;
  account?: ReactNode;
}) {
  return (
    <div className="field">
      <UpdateBanner />
      <header className="field-top">
        <Image
          src="/brand/homedesk-mark.svg"
          alt={t("shell.product.name")}
          width={32}
          height={32}
        />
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
