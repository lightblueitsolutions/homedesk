import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { loadWalletPage } from "@/modules/memberships/server/data";
import { WalletView } from "@/modules/memberships/ui/WalletView";
import { linkFormats } from "@/core/regional/server";

export const metadata: Metadata = {
  title: `${t("memberships.wallet.title")} · ${t("shell.product.name")}`,
  robots: { index: false, follow: false },
};

/**
 * The customer's read-only wallet page (Phase 3 section 6.3), reached by a 7-day random link the
 * shop sent. Nobody signs in; the server reads it with the link's code only.
 */
export default async function WalletSharePage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = await params;
  const [page, formats] = await Promise.all([loadWalletPage(code), linkFormats("wallet", code)]);
  return <WalletView page={page} formats={formats} />;
}
