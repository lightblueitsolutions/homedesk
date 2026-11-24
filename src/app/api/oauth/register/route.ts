import { visitorIp } from "@/core/auth/request";
import { serverKeyClient } from "@/core/auth/supabase";
import { SCOPE, isRedirectUri } from "@/modules/ai-connector/lib/oauth";
import { aiJson, preflight, readBody } from "@/modules/ai-connector/server/http";

// Dynamic client registration (RFC 7591), which MCP assistants use to introduce themselves.
// Registering grants nothing: a person must still sign in and tap Allow.
export async function POST(request: Request) {
  const body = await readBody(request);
  if (!body) return aiJson({ error: "invalid_client_metadata" }, 400);
  const uris = body.redirect_uris;
  if (!Array.isArray(uris) || uris.length < 1 || uris.length > 5 || !uris.every(isRedirectUri))
    return aiJson({ error: "invalid_redirect_uri" }, 400);
  const method = body.token_endpoint_auth_method;
  if (method !== undefined && method !== "none")
    return aiJson(
      { error: "invalid_client_metadata", error_description: "Only public clients (none)." },
      400,
    );
  const name = typeof body.client_name === "string" ? body.client_name.slice(0, 100) : "";

  const { data, error } = await serverKeyClient().rpc("ai_register_client", {
    p_name: name,
    p_redirect_uris: uris,
    p_ip: visitorIp(request.headers),
  });
  if (error || !data) return aiJson({ error: "temporarily_unavailable" }, 503);
  const r = data as { outcome: string; client_id?: string; client_name?: string };
  if (r.outcome === "too_many") return aiJson({ error: "too_many_requests" }, 429);
  if (r.outcome !== "ok") return aiJson({ error: "invalid_redirect_uri" }, 400);
  return aiJson(
    {
      client_id: r.client_id,
      client_id_issued_at: Math.floor(Date.now() / 1000),
      client_name: r.client_name,
      redirect_uris: uris,
      grant_types: ["authorization_code", "refresh_token"],
      response_types: ["code"],
      token_endpoint_auth_method: "none",
      scope: SCOPE,
    },
    201,
  );
}

export function OPTIONS() {
  return preflight();
}
