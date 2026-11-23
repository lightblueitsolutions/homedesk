import { describe, expect, it } from "vitest";
import {
  authorizationServerMetadata,
  connectorLink,
  isKnownAssistantHost,
  isRedirectUri,
  protectedResourceMetadata,
  readAuthorizeRequest,
  returnUrl,
} from "./oauth";

const challenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM";
const good = {
  response_type: "code",
  client_id: "hdc_abcdefghijklmnopqrstuvwxyz",
  redirect_uri: "https://claude.ai/api/mcp/auth_callback",
  code_challenge: challenge,
  code_challenge_method: "S256",
  state: "xyz",
};

describe("AI connector sign-in rules (DL-1007)", () => {
  it("publishes the connector link and the standard addresses", () => {
    expect(connectorLink("https://hd.example")).toBe("https://hd.example/api/mcp");
    expect(protectedResourceMetadata("https://hd.example")).toMatchObject({
      resource: "https://hd.example/api/mcp",
      authorization_servers: ["https://hd.example"],
    });
    const as = authorizationServerMetadata("https://hd.example");
    expect(as.code_challenge_methods_supported).toEqual(["S256"]);
    expect(as.token_endpoint_auth_methods_supported).toEqual(["none"]);
    expect(as.registration_endpoint).toBe("https://hd.example/api/oauth/register");
  });

  it("accepts https return addresses, and plain http only to this computer", () => {
    expect(isRedirectUri("https://chatgpt.com/connector_platform_oauth_redirect")).toBe(true);
    expect(isRedirectUri("http://127.0.0.1:33418/callback")).toBe(true);
    expect(isRedirectUri("http://localhost:6274/oauth/callback")).toBe(true);
    expect(isRedirectUri("http://evil.example/cb")).toBe(false);
    expect(isRedirectUri("https://a.example/cb#x")).toBe(false);
    expect(isRedirectUri("https://user:pw@a.example/cb")).toBe(false);
    expect(isRedirectUri("javascript:alert(1)")).toBe(false);
    expect(isRedirectUri(42)).toBe(false);
  });

  it("reads a complete request and refuses anything without PKCE S256", () => {
    expect(readAuthorizeRequest(good)).toEqual({
      clientId: good.client_id,
      redirectUri: good.redirect_uri,
      codeChallenge: challenge,
      state: "xyz",
    });
    expect(readAuthorizeRequest({ ...good, code_challenge_method: "plain" })).toBeNull();
    expect(readAuthorizeRequest({ ...good, code_challenge: undefined })).toBeNull();
    expect(readAuthorizeRequest({ ...good, response_type: "token" })).toBeNull();
    expect(readAuthorizeRequest({ ...good, client_id: "someone" })).toBeNull();
  });

  it("adds the result and the issuer to the return address", () => {
    const u = new URL(
      returnUrl("https://a.example/cb?x=1", { code: "c", state: "s" }, "https://hd.example"),
    );
    expect(u.searchParams.get("x")).toBe("1");
    expect(u.searchParams.get("code")).toBe("c");
    expect(u.searchParams.get("state")).toBe("s");
    expect(u.searchParams.get("iss")).toBe("https://hd.example");
  });

  it("knows the common assistants' return hosts, and nothing that only looks like them (review S3)", () => {
    for (const h of ["claude.ai", "chatgpt.com", "chat.openai.com", "127.0.0.1:43219", "localhost"])
      expect(isKnownAssistantHost(h), h).toBe(true);
    for (const h of [
      "claude.ai.evil.example",
      "evilclaude.ai",
      "chatgpt.com-login.example",
      "example.com",
    ])
      expect(isKnownAssistantHost(h), h).toBe(false);
  });
});
