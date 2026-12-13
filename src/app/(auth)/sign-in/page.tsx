import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { isEmailConfigured } from "@/core/auth/email";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { SignInFlow } from "@/modules/access/ui/SignInFlow";
import { oneParam } from "../params";
import { OfflineWipe } from "@/modules/offline/components/OfflineWipe";

export const metadata: Metadata = {
  title: `${t("access.signIn.title")} · ${t("shell.product.name")}`,
};

type Params = Promise<Record<string, string | string[] | undefined>>;

export default async function SignInPage({ searchParams }: { searchParams: Params }) {
  const sp = await searchParams;
  return (
    <AuthFrame
      title={t("access.signIn.welcome", { product: t("shell.product.name") })}
      subtitle={t("access.signIn.subtitle")}
    >
      <SignInFlow portal="staff" next={oneParam(sp.next)} emailReady={isEmailConfigured()} />
      <OfflineWipe />
    </AuthFrame>
  );
}
