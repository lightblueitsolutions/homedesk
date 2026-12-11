import { spawnSync } from "node:child_process";
import { expect, test, type Page } from "@playwright/test";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import {
  StreamableHTTPClientTransport,
  StreamableHTTPError,
} from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import type { OAuthClientProvider } from "@modelcontextprotocol/sdk/client/auth.js";
import type {
  OAuthClientInformationMixed,
  OAuthClientMetadata,
  OAuthTokens,
} from "@modelcontextprotocol/sdk/shared/auth.js";
import { UnauthorizedError } from "@modelcontextprotocol/sdk/client/auth.js";
import { storageStateFor } from "./people";

// AI connector (DL-1000 to DL-1012), end to end with the official MCP client: the client finds
// HomeDesk's sign-in by itself, registers, the person signs in and taps Allow in a real browser,
// and the client then uses the tools as that person. Then the person disconnects it in Settings.
test.describe.configure({ mode: "serial" });

function sql(query: string): string {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set.");
  const r = spawnSync("psql", [url, "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1", "-c", query], {
    encoding: "utf8",
  });
  if (r.status !== 0) throw new Error(`psql failed: ${r.stderr}`);
  return r.stdout.trim();
}

const CALLBACK = "http://127.0.0.1:43219/callback";

/** What an AI assistant keeps between steps (its registration, PKCE proof and tokens). */
class TestAssistant implements OAuthClientProvider {
  info?: OAuthClientInformationMixed;
  saved?: OAuthTokens;
  verifier = "";
  authUrl?: URL;
  get redirectUrl() {
    return CALLBACK;
  }
  get clientMetadata(): OAuthClientMetadata {
    return {
      client_name: "E2E MCP client",
      redirect_uris: [CALLBACK],
      grant_types: ["authorization_code", "refresh_token"],
      response_types: ["code"],
      token_endpoint_auth_method: "none",
    };
  }
  clientInformation() {
    return this.info;
  }
  saveClientInformation(info: OAuthClientInformationMixed) {
    this.info = info;
  }
  tokens() {
    return this.saved;
  }
  saveTokens(tokens: OAuthTokens) {
    this.saved = tokens;
  }
  redirectToAuthorization(url: URL) {
    this.authUrl = url;
  }
  saveCodeVerifier(v: string) {
    this.verifier = v;
  }
  codeVerifier() {
    return this.verifier;
  }
}

/** Opens the assistant's sign-in link in the browser, taps Allow, and returns the code. */
async function allowInBrowser(page: Page, url: URL): Promise<string> {
  let landed: URL | null = null;
  await page.route("http://127.0.0.1:43219/**", async (route) => {
    landed = new URL(route.request().url());
    await route.fulfill({ status: 200, contentType: "text/plain", body: "back at the assistant" });
  });
  await page.goto(url.toString());
  await expect(page.getByText("wants to use HomeDesk as you.")).toBeVisible();
  await expect(page.getByText("Record or change money, cash or payments")).toBeVisible();
  // The Allow screen stays inside a phone's width.
  for (const width of [320, 390, 1366]) {
    await page.setViewportSize({ width, height: 900 });
    const sideways = await page.evaluate(
      () => document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
    );
    expect(sideways, `sideways scroll at ${width}px`).toBe(false);
  }
  await page.getByRole("button", { name: "Allow" }).click();
  await expect.poll(() => landed?.searchParams.get("code") ?? null).not.toBeNull();
  const back = landed as unknown as URL;
  expect(back.searchParams.get("iss")).toMatch(/^http/);
  return back.searchParams.get("code")!;
}

test.describe("an AI assistant connects to HomeDesk as the Owner", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("the connector link asks for sign-in and publishes where to sign in", async ({
    request,
    baseURL,
  }) => {
    const r = await request.post("/api/mcp", { data: { jsonrpc: "2.0", id: 1, method: "ping" } });
    expect(r.status()).toBe(401);
    expect(r.headers()["www-authenticate"]).toContain(
      `resource_metadata="${baseURL}/.well-known/oauth-protected-resource/api/mcp"`,
    );
    const pr = await (await request.get("/.well-known/oauth-protected-resource/api/mcp")).json();
    expect(pr.resource).toBe(`${baseURL}/api/mcp`);
    const as = await (await request.get("/.well-known/oauth-authorization-server")).json();
    expect(as.code_challenge_methods_supported).toEqual(["S256"]);
    const bad = await request.post("/api/mcp", {
      headers: { Authorization: `Bearer ${"x".repeat(43)}` },
      data: { jsonrpc: "2.0", id: 1, method: "ping" },
    });
    expect(bad.status()).toBe(401);
  });

  test("the Owner turns it on, connects an assistant, uses it, and disconnects it", async ({
    page,
    baseURL,
  }) => {
    // 1. Settings: the company switch (off by default) and the link to copy.
    await page.goto("/settings/ai-connector");
    const toggle = page.getByRole("switch", { name: /AI connector/ });
    if ((await toggle.getAttribute("aria-checked")) !== "true") {
      await toggle.click();
      await expect(toggle).toHaveAttribute("aria-checked", "true");
    }
    await expect(page.getByText(`${baseURL}/api/mcp`)).toBeVisible();

    // 2. The MCP client finds the sign-in itself and sends the person to it.
    const assistant = new TestAssistant();
    const link = new URL(`${baseURL}/api/mcp`);
    const first = new StreamableHTTPClientTransport(link, { authProvider: assistant });
    const client = new Client({ name: "e2e", version: "1.0.0" });
    await expect(client.connect(first)).rejects.toBeInstanceOf(UnauthorizedError);
    expect(assistant.info?.client_id).toMatch(/^hdc_/);
    expect(assistant.authUrl?.pathname).toBe("/oauth/authorize");

    // 3. The person taps Allow; the client exchanges the code (with its PKCE proof).
    const code = await allowInBrowser(page, assistant.authUrl!);
    await first.finishAuth(code);
    expect(assistant.saved?.access_token).toMatch(/^[A-Za-z0-9_-]{43}$/);

    // 4. The client uses HomeDesk as the Owner.
    const connected = new Client({ name: "e2e", version: "1.0.0" });
    await connected.connect(new StreamableHTTPClientTransport(link, { authProvider: assistant }));
    const { tools } = await connected.listTools();
    expect(tools.map((t) => t.name)).toContain("create_first_entry");
    expect(tools.map((t) => t.name)).not.toContain("record_payment");

    const me = await connected.callTool({ name: "whoami", arguments: {} });
    expect(me.isError).toBe(false);
    expect(JSON.stringify(me.structuredContent)).toContain("Demo Healthcare");

    const ws = (await connected.callTool({ name: "list_workspaces", arguments: {} }))
      .structuredContent as {
      workspaces: Array<{ id: string }>;
      branches: Array<{ id: string }>;
    };
    expect(ws.workspaces.length).toBeGreaterThan(0);

    // The other company stays out of reach.
    const other = await connected.callTool({
      name: "find_customers",
      arguments: { query: "Test Customer B" },
    });
    expect((other.structuredContent as { customers: unknown[] }).customers).toEqual([]);
    const otherNote = await connected.callTool({
      name: "add_customer_note",
      arguments: { customer_id: "e2d00000-0000-4000-8000-000000000001", note: "should not save" },
    });
    expect(otherNote.isError).toBe(true);

    // A change, through the screens' own door, marked "via AI connector" in the activity log.
    const mobile = `9${String(Math.floor(Math.random() * 1e9)).padStart(9, "0")}`;
    const created = await connected.callTool({
      name: "create_first_entry",
      arguments: {
        branch_id: "d1b00000-0000-4000-8000-000000000001",
        workspace_ids: [ws.workspaces[0]!.id],
        mobile,
        customer_name: "Assistant Customer",
        needs_text: "Booked by the AI connector test",
        address_text: "5 Connector Lane",
        pin_code: "682001",
      },
    });
    expect(created.isError, JSON.stringify(created.content)).toBe(false);
    expect(
      sql(`select count(*) from public.activity_log l join public.jobs j on j.id = l.record_id
           join public.customers c on c.id = j.customer_id
           where c.mobile = app.normalise_phone('${mobile}', '+91') and l.via = 'ai_connector'`),
    ).not.toBe("0");

    // A tool the database refuses for an assistant: nothing here can cancel or pay, so try the
    // door through a stage move to a stage of another company's workspace.
    const refused = await connected.callTool({
      name: "move_order_stage",
      arguments: {
        job_id: sql(
          `select j.id from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = app.normalise_phone('${mobile}', '+91') limit 1`,
        ),
        stage_id: "e2000000-0000-4000-8000-0000000000ff",
      },
    });
    expect(refused.isError).toBe(true);

    // 5. Settings lists the connection; Disconnect ends it at once.
    await page.unroute("http://127.0.0.1:43219/**");
    await page.setViewportSize({ width: 1366, height: 900 });
    await page.goto("/settings/ai-connector");
    await expect(page.getByRole("cell", { name: "E2E MCP client" }).first()).toBeVisible();
    await page.getByRole("button", { name: "Disconnect" }).first().click();
    await expect(page.getByText("Disconnected.")).toBeVisible();

    const r = await page.request.post("/api/mcp", {
      headers: { Authorization: `Bearer ${assistant.saved!.access_token}` },
      data: { jsonrpc: "2.0", id: 9, method: "tools/list" },
    });
    expect(r.status()).toBe(401);
    // Its refresh token is dead too.
    const refreshed = await page.request.post("/api/oauth/token", {
      form: {
        grant_type: "refresh_token",
        refresh_token: assistant.saved!.refresh_token!,
        client_id: assistant.info!.client_id,
      },
    });
    expect(refreshed.status()).toBe(400);
    await connected.close().catch(() => undefined);
    expect(StreamableHTTPError).toBeDefined();
  });
});

test.describe("the Allow screen approves only the request it shows (review B2)", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("a sign-in started in another tab meanwhile makes Allow refuse", async ({
    page,
    context,
    baseURL,
  }) => {
    const link = new URL(`${baseURL}/api/mcp`);
    const begin = async () => {
      const a = new TestAssistant();
      const c = new Client({ name: "e2e", version: "1.0.0" });
      await expect(
        c.connect(new StreamableHTTPClientTransport(link, { authProvider: a })),
      ).rejects.toBeInstanceOf(UnauthorizedError);
      return a.authUrl!;
    };
    let landed = false;
    await context.route("http://127.0.0.1:43219/**", async (route) => {
      landed = true;
      await route.fulfill({ status: 200, contentType: "text/plain", body: "back" });
    });
    await page.goto((await begin()).toString());
    await expect(page.getByText("wants to use HomeDesk as you.")).toBeVisible();
    // Another tab starts a different assistant's sign-in; it replaces the waiting request.
    const other = await context.newPage();
    await other.goto((await begin()).toString());
    await expect(other.getByText("wants to use HomeDesk as you.")).toBeVisible();
    await other.close();
    // Allow on the first screen approves nothing and sends nothing anywhere.
    await page.getByRole("button", { name: "Allow" }).click();
    await expect(page.getByText("Another sign-in started meanwhile")).toBeVisible();
    expect(landed).toBe(false);
    await context.unroute("http://127.0.0.1:43219/**");
  });
});

test.describe("a role without the permission", () => {
  test.use({ storageState: storageStateFor("field") });

  test("field staff see why they cannot connect, and no link", async ({ page }) => {
    await page.goto("/settings/ai-connector");
    await expect(page.getByText("Your role does not include")).toBeVisible();
    await expect(page.getByRole("button", { name: "Copy link" })).toHaveCount(0);
    await expect(page.getByRole("switch", { name: /AI connector/ })).toHaveCount(0);
  });
});
