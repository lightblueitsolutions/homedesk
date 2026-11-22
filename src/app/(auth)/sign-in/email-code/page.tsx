import { t } from "@/core/i18n";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { EmailCodeStart } from "@/modules/access/ui/EmailCodeStart";

export default function EmailCodePage() {
  return (
    <AuthFrame title={t("access.signIn.title")} subtitle={t("access.code.emailSubtitle")}>
      <EmailCodeStart />
    </AuthFrame>
  );
}
