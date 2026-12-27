import type { Metadata } from "next";
import { BrandMark } from "@/core/ui/BrandMark";
import { t } from "@/core/i18n";
import { linkAnswer } from "@/core/auth/link-read";
import { serverKeyClient } from "@/core/auth/supabase";
import { isLinkCode, rateStateKey, type WorkspaceType } from "@/modules/messaging/model";
import { RatingForm } from "@/modules/messaging/components/RatingForm";
import "@/modules/messaging/components/messaging.css";
import { linkFormats } from "@/core/regional/server";

export const metadata: Metadata = {
  title: `${t("messaging.rate.pageTitle")} · ${t("shell.product.name")}`,
};

type Page = {
  state: string;
  trade_name?: string;
  job_date?: string;
  workspace_type?: WorkspaceType;
};

/**
 * The customer's rating page (Phase 1 section 11.2), reached by a one-time random link. Nobody
 * signs in. It shows only the branch's trade name and the job date, with HomeDesk visible.
 */
export default async function RatingPage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = await params;
  let page: Page = { state: "not_found" };
  if (isLinkCode(code)) {
    const answer = await serverKeyClient().rpc("rating_page", { p_token: code });
    page = linkAnswer<Page>("rating_page", answer);
  }
  const date = page.job_date ? (await linkFormats("rating", code)).day(page.job_date) : "";
  return (
    <main className="msg-rate">
      <div className="msg-rate__card">
        {page.trade_name ? <p className="msg-rate__brand">{page.trade_name}</p> : null}
        {page.state === "open" && page.trade_name && page.workspace_type ? (
          <RatingForm
            code={code}
            trade={page.trade_name}
            date={date}
            workspaceType={page.workspace_type}
          />
        ) : (
          <p role="status">{t(rateStateKey(page.state))}</p>
        )}
        <p className="msg-rate__foot">
          <BrandMark size={16} /> {t("messaging.rate.poweredBy")}
        </p>
      </div>
    </main>
  );
}
