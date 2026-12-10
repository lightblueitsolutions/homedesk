import { t } from "@/core/i18n";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { OtpCard } from "@/modules/access/ui/OtpCard";

export default function CodePage() {
  return (
    <AuthFrame
      title={t("access.signIn.welcome", { product: t("shell.product.name") })}
      subtitle={t("access.signIn.subtitle")}
    >
      <OtpCard mode="session" backHref="/platform/sign-in" startAgainHref="/platform/sign-in" />
    </AuthFrame>
  );
}
