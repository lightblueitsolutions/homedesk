import { t } from "@/core/i18n";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { SignInFlow } from "@/modules/access/ui/SignInFlow";

export default async function PlatformSignInPage() {
  return (
    <AuthFrame
      title={t("access.signIn.platformTitle")}
      subtitle={t("access.signIn.platformSubtitle")}
    >
      <SignInFlow portal="platform" />
    </AuthFrame>
  );
}
