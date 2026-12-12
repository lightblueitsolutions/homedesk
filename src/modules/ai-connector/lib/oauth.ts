// The parts of the AI connector's sign-in (OAuth 2.1, as the MCP standard requires) that need no
// server: the published addresses, and checking what an assistant sends. DL-1007.

export const MCP_PATH = "/api/mcp";
import { PRODUCT_NAME } from "@/core/config/product";
export const SCOPE = "homedesk";
export const PROTOCOL_VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"] as const;

/** The connector link people copy: the MCP address of this HomeDesk site. */
export function connectorLink(origin: string): string {
  return `${origin}${MCP_PATH}`;
}

export function protectedResourceMetadata(origin: string) {
  return {
    resource: connectorLink(origin),
    authorization_servers: [origin],
    scopes_supported: [SCOPE],
    bearer_methods_supported: ["header"],
    resource_name: PRODUCT_NAME,
  };
}

export function authorizationServerMetadata(origin: string) {
  return {
    issuer: origin,
    authorization_endpoint: `${origin}/oauth/authorize`,
    token_endpoint: `${origin}/api/oauth/token`,
    registration_endpoint: `${origin}/api/oauth/register`,
    revocation_endpoint: `${origin}/api/oauth/revoke`,
    response_types_supported: ["code"],
    grant_types_supported: ["authorization_code", "refresh_token"],
    code_challenge_methods_supported: ["S256"],
    token_endpoint_auth_methods_supported: ["none"],
    revocation_endpoint_auth_methods_supported: ["none"],
    scopes_supported: [SCOPE],
  };
}

/** The same rule as the database's app.ai_redirect_ok: https anywhere, plain http only locally. */
export function isRedirectUri(v: unknown): v is string {
  if (typeof v !== "string" || v.length > 500 || v.includes("#") || /\s/.test(v)) return false;
  try {
    const u = new URL(v);
    if (u.username || u.password) return false;
    if (u.protocol === "https:") return /^[A-Za-z0-9.-]+$/.test(u.hostname);
    return u.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(u.hostname);
  } catch {
    return false;
  }
}

export interface AuthorizeRequest {
  clientId: string;
  redirectUri: string;
  codeChallenge: string;
  state: string | null;
}

/** Reads an authorization request; null when anything required is missing or malformed. */
export function readAuthorizeRequest(
  q: Record<string, string | string[] | undefined>,
): AuthorizeRequest | null {
  const one = (k: string) => {
    const v = q[k];
    return typeof v === "string" ? v : undefined;
  };
  const clientId = one("client_id");
  const redirectUri = one("redirect_uri");
  const challenge = one("code_challenge");
  const state = one("state");
  if (one("response_type") !== "code") return null;
  if (!clientId || !/^hdc_[A-Za-z0-9_-]{20,64}$/.test(clientId)) return null;
  if (!isRedirectUri(redirectUri)) return null;
  if (one("code_challenge_method") !== "S256") return null;
  if (!challenge || !/^[A-Za-z0-9_-]{43}$/.test(challenge)) return null;
  if (state !== undefined && state.length > 500) return null;
  return { clientId, redirectUri, codeChallenge: challenge, state: state ?? null };
}

/** The assistant's return address with the result added (the code, or an error), and our issuer. */
export function returnUrl(
  redirectUri: string,
  params: Record<string, string | null>,
  issuer: string,
): string {
  const u = new URL(redirectUri);
  for (const [k, v] of Object.entries(params)) if (v !== null) u.searchParams.set(k, v);
  u.searchParams.set("iss", issuer);
  return u.toString();
}

/** The assistants people commonly connect, by the host their sign-in returns to. */
export function isKnownAssistantHost(host: string): boolean {
  const h = host.toLowerCase().replace(/:\d+$/, "");
  if (h === "localhost" || h === "127.0.0.1" || h === "[::1]") return true;
  return ["claude.ai", "claude.com", "chatgpt.com", "openai.com"].some(
    (d) => h === d || h.endsWith(`.${d}`),
  );
}
