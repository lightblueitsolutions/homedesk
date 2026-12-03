import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireSuperAdmin } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadTemplates } from "@/modules/sms/server/data";
import { addTemplate, switchTemplate } from "@/modules/sms/server/platform-actions";
import { TemplatesPanel } from "@/modules/sms/ui/TemplatesPanel";

export const metadata: Metadata = {
  title: `${t("sms.templates.title")} · ${t("shell.product.name")}`,
};

/** Super admin: the DLT-registered SMS texts (Phase 3 section 3.1). */
export default async function SmsTextsPage() {
  await requireSuperAdmin();
  const templates = await loadTemplates(await userClient());
  return (
    <>
      <header>
        <a className="platform-back" href="/platform">
          {t("platform.tenant.back")}
        </a>
        <h1 className="platform-h1">{t("sms.templates.title")}</h1>
        <p className="platform-row__muted">{t("sms.templates.intro")}</p>
      </header>
      <TemplatesPanel templates={templates} add={addTemplate} toggle={switchTemplate} />
    </>
  );
}
