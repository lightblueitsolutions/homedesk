import { t } from "@/core/i18n";
import { PageHeader } from "@/core/ui";

export default function HomePage() {
  return (
    <div className="app-stack">
      <PageHeader title={t("shell.home.title")} breadcrumbs={[t("shell.home.breadcrumb")]} />
      <p className="app-empty">{t("shell.home.empty")}</p>
    </div>
  );
}
