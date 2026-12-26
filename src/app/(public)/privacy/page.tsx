import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { LegalPage } from "@/modules/legal/LegalPage";

export const metadata: Metadata = {
  title: `${t("legal.privacy.title")} · ${t("shell.product.name")}`,
};

/** Open to everyone. A draft until the lawyer has checked it (audit SEC-04, DL-5385). */
export default function PrivacyPage() {
  return <LegalPage page="privacy" />;
}
