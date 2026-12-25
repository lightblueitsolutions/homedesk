import { t } from "@/core/i18n";
import "./legal.css";

/**
 * "Privacy" and "Terms" under the sign-in form. Pages that customers open show only "Privacy": the
 * terms are between us and the company.
 */
export function LegalLinks({ forCustomer = false }: { forCustomer?: boolean }) {
  // A half-filled form stays where it is when the page opens beside it.
  const open = forCustomer ? { target: "_blank", rel: "noopener" } : {};
  return (
    <nav className="legal-links" aria-label={t("legal.linksLabel")}>
      <a href="/privacy" {...open}>
        {t("legal.privacyLink")}
      </a>
      {forCustomer ? null : <a href="/terms">{t("legal.termsLink")}</a>}
    </nav>
  );
}
