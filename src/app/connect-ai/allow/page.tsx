import type { Metadata } from "next";
import { cookies } from "next/headers";
import { t } from "@/core/i18n";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { ConnectPanel } from "@/modules/ai-assistant/components/ConnectPanel";
import { CONNECT_COOKIE, validAuthorizationId } from "@/modules/ai-assistant/lib/connect";
import { refusalText } from "@/modules/ai-assistant/lib/view";
import { connectView } from "@/modules/ai-assistant/server/connect";

export const metadata: Metadata = {
  title: `${t("aiAssistant.connect.titlePlain")} · ${t("shell.product.name")}`,
};

type Params = Promise<Record<string, string | string[] | undefined>>;

/**
 * The AI connect page (standard 6.1 §22.2). The AI app opens it through Supabase's OAuth server;
 * the proxy has already sent a signed-out visitor through the normal sign-in (with its email code
 * where the company uses one) and back here. Shows who is signed in, the company and the AI app's
 * name, then Allow or Cancel, or why it cannot connect. HomeDesk's own staff are refused.
 */
export default async function ConnectAllowPage({ searchParams }: { searchParams: Params }) {
  const sp = await searchParams;
  const fromQuery = Array.isArray(sp.authorization_id)
    ? sp.authorization_id[0]
    : sp.authorization_id;
  const aid = validAuthorizationId(fromQuery)
    ? fromQuery
    : (await cookies()).get(CONNECT_COOKIE)?.value;
  const valid = validAuthorizationId(aid);
  const view = valid ? await connectView(aid) : ({ kind: "expired" } as const);
  const named = "appName" in view;
  const appName = named ? view.appName : t("aiAssistant.connect.yourApp");
  const state = "state" in view ? view.state : null;
  return (
    <AuthFrame
      eyebrow={t("aiAssistant.connect.eyebrow")}
      title={
        named
          ? t("aiAssistant.connect.title", { app: appName })
          : t("aiAssistant.connect.titlePlain")
      }
      subtitle={
        named ? t("aiAssistant.connect.lead", { app: appName }) : t("aiAssistant.connect.leadPlain")
      }
    >
      <ConnectPanel
        authorizationId={valid ? aid : ""}
        view={view.kind}
        appName={appName}
        redirectUrl={view.kind === "redirect" ? view.url : undefined}
        refusal={view.kind === "refused" ? (refusalText(view.reason) ?? undefined) : undefined}
        who={
          state
            ? {
                name: state.user_name,
                username: state.username,
                company: state.company,
                role: state.role_name,
              }
            : undefined
        }
      />
    </AuthFrame>
  );
}
