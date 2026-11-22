import type { ReactNode } from "react";
import Image from "next/image";
import { t } from "@/core/i18n";
import "./auth.css";

/** The frame of every sign-in, code and link screen. */
export function AuthFrame({
  title,
  subtitle,
  children,
}: {
  title: string;
  subtitle?: string;
  children: ReactNode;
}) {
  return (
    <main id="main" className="auth">
      <div className="auth-card">
        <div className="auth-brand">
          <Image
            src="/brand/homedesk-lockup-horizontal.svg"
            alt={t("shell.product.name")}
            width={148}
            height={32}
            priority
          />
        </div>
        <div className="auth-head">
          <h1>{title}</h1>
          {subtitle ? <p>{subtitle}</p> : null}
        </div>
        {children}
      </div>
    </main>
  );
}
