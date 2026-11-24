import type { Metadata } from "next";
import { headers } from "next/headers";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { t } from "@/core/i18n";
import { connectorLink } from "@/modules/ai-connector/lib/oauth";
import {
  AiConnectorScreen,
  type Connection,
  type ConnectorState,
} from "@/modules/ai-connector/components/AiConnectorScreen";
import { disconnectAssistant, setConnectorOn } from "./actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("aiConnector.settings.title")} · ${t("shell.product.name")}`,
};

function origin(h: Headers): string {
  const configured = process.env.NEXT_PUBLIC_SITE_URL?.trim();
  if (configured) {
    try {
      return new URL(configured).origin;
    } catch {
      // fall through to this request's address
    }
  }
  const host = h.get("x-forwarded-host") ?? h.get("host") ?? "localhost";
  const proto = h.get("x-forwarded-proto") ?? (host.startsWith("localhost") ? "http" : "https");
  return `${proto}://${host}`;
}

/**
 * Settings, AI connector (DL-1010): the Owner's company switch, the connector link to copy, how to
 * connect, and the connected assistants with Disconnect. Everyone signed in may open it: what
 * they may do is decided by the database (my_ai_connector, ai_connections).
 */
export default async function AiConnectorPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [{ data: state }, { data: list }] = await Promise.all([
    db.rpc("my_ai_connector"),
    db.rpc("ai_connections"),
  ]);
  const s = (state ?? {}) as Partial<ConnectorState>;
  return (
    <AiConnectorScreen
      state={{
        is_on: Boolean(s.is_on),
        may_connect: Boolean(s.may_connect),
        has_permission: Boolean(s.has_permission),
        is_owner: me.isOwner,
      }}
      link={connectorLink(origin(await headers()))}
      connections={(list ?? []) as Connection[]}
      setOn={setConnectorOn}
      disconnect={disconnectAssistant}
    />
  );
}
