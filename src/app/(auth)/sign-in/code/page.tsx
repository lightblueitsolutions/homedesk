import { t } from "@/core/i18n";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { CodeForm } from "@/modules/access/ui/CodeForm";

export default function CodePage() {
  return (
    <AuthFrame title={t("access.code.title")} subtitle={t("access.code.subtitle")}>
      <CodeForm mode="session" restartHref="/sign-in" />
    </AuthFrame>
  );
}
