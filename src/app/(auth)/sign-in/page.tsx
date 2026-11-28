import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { SignInForm } from "@/modules/access/ui/SignInForm";
import { oneParam, reasonNotice } from "../notice";
import { OfflineWipe } from "@/modules/offline/components/OfflineWipe";

export const metadata: Metadata = {
  title: `${t("access.signIn.title")} · ${t("shell.product.name")}`,
};

type Params = Promise<Record<string, string | string[] | undefined>>;

export default async function SignInPage({ searchParams }: { searchParams: Params }) {
  const sp = await searchParams;
  return (
    <AuthFrame title={t("access.signIn.title")} subtitle={t("access.signIn.subtitle")}>
      <SignInForm portal="staff" notice={reasonNotice(sp.reason)} next={oneParam(sp.next)} />
      <OfflineWipe />
    </AuthFrame>
  );
}
