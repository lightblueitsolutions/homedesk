import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { t } from "@/core/i18n";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { ConsentScreen } from "@/modules/ai-connector/components/ConsentScreen";
import { loadClient } from "@/modules/ai-connector/server/client";
import { readRequest } from "@/modules/ai-connector/server/request-cookie";

export const metadata: Metadata = {
  title: `${t("aiConnector.consent.title")} · ${t("shell.product.name")}`,
};

type Params = Promise<Record<string, string | string[] | undefined>>;

/**
 * The Allow screen an AI assistant opens (DL-1007): who is asking, what it will and will never be
 * able to do, and Allow or Cancel. Shown only to a signed-in staff member whose company has the
 * connector on and whose role may connect one; otherwise it says why.
 */
export default async function ConsentPage({ searchParams }: { searchParams: Params }) {
  const sp = await searchParams;
  if (sp.problem === "replaced") {
    return (
      <AuthFrame title={t("aiConnector.consent.replacedTitle")}>
        <p className="auth-help">{t("aiConnector.consent.replaced")}</p>
      </AuthFrame>
    );
  }
  const req = sp.problem ? null : await readRequest();
  const client = req ? await loadClient(req.clientId) : null;
  if (!req || !client || !client.redirect_uris.includes(req.redirectUri)) {
    return (
      <AuthFrame title={t("aiConnector.consent.invalidTitle")}>
        <p className="auth-help">{t("aiConnector.consent.invalid")}</p>
      </AuthFrame>
    );
  }

  const me = await getAccess();
  if (!me) redirect("/sign-in?next=/oauth/consent");
  const host = new URL(req.redirectUri).host;
  if (me.kind !== "staff") {
    return (
      <AuthFrame title={t("aiConnector.consent.title")}>
        <ConsentScreen
          mode="blocked"
          message={t("aiConnector.consent.staffOnly")}
          host={host}
          requestId={req.requestId}
        />
      </AuthFrame>
    );
  }

  const { data } = await (await userClient()).rpc("my_ai_connector");
  const state = (data ?? {}) as { is_on?: boolean; may_connect?: boolean };
  const subtitle = t("aiConnector.consent.subtitle", { name: me.fullName, company: me.company });
  if (!state.is_on || !state.may_connect) {
    const key = !state.is_on ? "off" : "noPermission";
    return (
      <AuthFrame title={t(`aiConnector.consent.${key}Title`)} subtitle={subtitle}>
        <ConsentScreen
          mode="blocked"
          message={t(`aiConnector.consent.${key}`)}
          host={host}
          requestId={req.requestId}
        />
      </AuthFrame>
    );
  }
  return (
    <AuthFrame title={t("aiConnector.consent.title")} subtitle={subtitle}>
      <ConsentScreen
        mode="ask"
        clientName={client.client_name}
        host={host}
        requestId={req.requestId}
      />
    </AuthFrame>
  );
}
