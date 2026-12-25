import { t } from "@/core/i18n";
import { en } from "@/locales/en/index.generated";
import { LegalLinks } from "./LegalLinks";
import "./legal.css";

/** The day the draft was last changed. Move it when the text changes. */
export const DRAFT_DAY = "25 December 2026";

/** The privacy notice or the terms, written in the language file section by section. */
export function LegalPage({ page }: { page: "privacy" | "terms" }) {
  const sections = en.legal[page].sections as Record<string, Record<string, string>>;
  return (
    <main id="main" className="legal">
      <p className="legal__product">{t("shell.product.name")}</p>
      <h1>{t(`legal.${page}.title`)}</h1>
      <p className="legal__intro">{t(`legal.${page}.intro`)}</p>
      <div className="legal__draft" role="note">
        <strong>{t("legal.draftTitle")}</strong>
        <p>{t("legal.draftBody")}</p>
        <p>{t("legal.version", { date: DRAFT_DAY })}</p>
      </div>
      {Object.entries(sections).map(([key, text]) => {
        const at = `legal.${page}.sections.${key}`;
        const items = Object.keys(text).filter((k) => k.startsWith("li"));
        return (
          <section key={key} aria-labelledby={`legal-${key}`}>
            <h2 id={`legal-${key}`}>{t(`${at}.title`)}</h2>
            {text.p1 ? <p>{t(`${at}.p1`)}</p> : null}
            {items.length ? (
              <ul>
                {items.map((k) => (
                  <li key={k}>{t(`${at}.${k}`)}</li>
                ))}
              </ul>
            ) : null}
            {text.p2 ? <p>{t(`${at}.p2`)}</p> : null}
          </section>
        );
      })}
      <footer className="legal__foot">
        <LegalLinks />
        <p>{t("legal.maker")}</p>
      </footer>
    </main>
  );
}
