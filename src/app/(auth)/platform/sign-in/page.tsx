import { t } from "@/core/i18n";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { SignInForm } from "@/modules/access/ui/SignInForm";
import { reasonNotice } from "../../notice";

type Params = Promise<Record<string, string | string[] | undefined>>;

export default async function PlatformSignInPage({ searchParams }: { searchParams: Params }) {
  const sp = await searchParams;
  return (
    <AuthFrame
      title={t("access.signIn.platformTitle")}
      subtitle={t("access.signIn.platformSubtitle")}
    >
      <SignInForm portal="platform" notice={reasonNotice(sp.reason)} />
    </AuthFrame>
  );
}
