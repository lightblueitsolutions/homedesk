import { t } from "@/core/i18n";
import { isEmailConfigured } from "@/core/auth/email";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { SignInFlow } from "@/modules/access/ui/SignInFlow";

export default function EmailCodePage() {
  return (
    <AuthFrame
      title={t("access.signIn.welcome", { product: t("shell.product.name") })}
      subtitle={t("access.signIn.subtitle")}
    >
      <SignInFlow portal="staff" start="identify" emailReady={isEmailConfigured()} />
    </AuthFrame>
  );
}
