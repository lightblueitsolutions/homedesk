import { t } from "@/core/i18n";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { NewPasswordForm } from "@/modules/access/ui/NewPasswordForm";

export default function NewPasswordPage() {
  return (
    <AuthFrame title={t("access.newPassword.title")} subtitle={t("access.signIn.subtitle")}>
      <NewPasswordForm />
    </AuthFrame>
  );
}
