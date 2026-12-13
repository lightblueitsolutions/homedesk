import type { Metadata } from "next";
import { t } from "@/core/i18n";
import "@/modules/driver-app/components/driver-app.css";

// The HomeDesk privacy policy (DL-4210), public so Google Play and anyone can read it. It covers
// the website and the Android driver app, with the location data first.
export const metadata: Metadata = {
  title: `${t("driverApp.privacy.title")} · ${t("shell.product.name")}`,
  robots: { index: true, follow: false },
};

const UPDATED = "2026-12-13";

const SECTIONS = [
  ["who", ["who"]],
  ["location", ["location1", "location2", "location3", "location4", "location5", "location6"]],
  ["other", ["other"]],
  ["share", ["share"]],
  ["security", ["security"]],
  ["choices", ["choices"]],
] as const;

export default function PrivacyPage() {
  const email = process.env.PRIVACY_CONTACT_EMAIL?.trim();
  return (
    <main className="privacy-page">
      <h1>{t("driverApp.privacy.title")}</h1>
      <p className="privacy-page__meta">{t("driverApp.privacy.updated", { date: UPDATED })}</p>
      <p>{t("driverApp.privacy.intro")}</p>
      {SECTIONS.map(([title, paras]) => (
        <section key={title}>
          <h2>{t(`driverApp.privacy.${title}Title`)}</h2>
          {paras.map((p) => (
            <p key={p}>{t(`driverApp.privacy.${p}`)}</p>
          ))}
        </section>
      ))}
      {email ? (
        <section>
          <h2>{t("driverApp.privacy.contactTitle")}</h2>
          <p>{t("driverApp.privacy.contact", { email })}</p>
        </section>
      ) : null}
    </main>
  );
}
