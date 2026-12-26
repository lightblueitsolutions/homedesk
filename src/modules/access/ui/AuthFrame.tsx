import type { ReactNode } from "react";
import Image from "next/image";
import { t } from "@/core/i18n";
import { LegalLinks } from "@/modules/legal/LegalLinks";
import "./auth.css";

/**
 * The frame of every sign-in, code and link screen: the form on the left, the brand panel on the
 * right (a strip above the form on a phone). After any sign-out everyone sees this same page.
 */
export function AuthFrame({
  title,
  subtitle,
  eyebrow,
  children,
}: {
  title: string;
  subtitle?: string;
  /** The small line above the title; the sign-in's own by default. */
  eyebrow?: string;
  children: ReactNode;
}) {
  return (
    <main id="main" className="auth">
      <section className="auth-side">
        <div className="auth-col">
          <p className="auth-eyebrow">{eyebrow ?? t("access.signIn.eyebrow")}</p>
          <h1 className="auth-title">{title}</h1>
          {subtitle ? <p className="auth-sub">{subtitle}</p> : null}
          <div className="auth-card">{children}</div>
          <LegalLinks />
          <p className="auth-credit">{t("access.signIn.credit")}</p>
        </div>
      </section>
      <aside className="auth-panel" aria-label={t("shell.product.name")}>
        <span className="auth-orb auth-orb--top" aria-hidden="true" />
        <span className="auth-orb auth-orb--bottom" aria-hidden="true" />
        <div className="auth-brandrow">
          <div className="auth-frame">
            <div className="auth-logo">
              <Image src="/brand/homedesk-mark.svg" alt="" width={225} height={225} priority />
            </div>
          </div>
          <div className="auth-brandtext">
            <p className="auth-name">{t("shell.product.name")}</p>
            <p className="auth-tagline">{t("access.signIn.tagline")}</p>
          </div>
        </div>
      </aside>
    </main>
  );
}
