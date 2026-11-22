import { t } from "@/core/i18n";

export default function FieldHomePage() {
  return (
    <div className="app-stack">
      <h1 className="heading">{t("shell.field.title")}</h1>
      <p className="app-empty">{t("shell.field.empty")}</p>
    </div>
  );
}
