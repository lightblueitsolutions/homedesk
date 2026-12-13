import { describe, expect, it, vi } from "vitest";
import {
  LATEST_VERSION,
  handleBody,
  handleMessage,
  negotiate,
  textResult,
  type Server,
} from "./protocol";

const tool = {
  name: "whoami",
  title: "Who am I",
  description: "The signed-in person.",
  inputSchema: { type: "object" },
  annotations: {
    readOnlyHint: true,
    destructiveHint: false,
    idempotentHint: true,
    openWorldHint: false as const,
  },
};

function server(): Server & { callTool: ReturnType<typeof vi.fn> } {
  return {
    name: "HomeDesk",
    version: "test",
    instructions: "Call whoami first.",
    listTools: () => [tool],
    callTool: vi.fn(async () => textResult("ok", { name: "Asha" })),
  };
}

describe("MCP over Streamable HTTP (standard 6.1 §22.1)", () => {
  it("answers initialize with a version it speaks, and the server's name", async () => {
    const r = (await handleMessage(server(), {
      jsonrpc: "2.0",
      id: 1,
      method: "initialize",
      params: { protocolVersion: "2025-06-18" },
    })) as { result: { protocolVersion: string; serverInfo: { name: string } } };
    expect(r.result.protocolVersion).toBe("2025-06-18");
    expect(r.result.serverInfo.name).toBe("HomeDesk");
    expect(negotiate("1999-01-01")).toBe(LATEST_VERSION);
  });

  it("gives no reply to a notification", async () => {
    expect(
      await handleMessage(server(), { jsonrpc: "2.0", method: "notifications/initialized" }),
    ).toBeNull();
  });

  it("lists tools and calls only a listed one", async () => {
    const s = server();
    const list = (await handleMessage(s, { jsonrpc: "2.0", id: 2, method: "tools/list" })) as {
      result: { tools: unknown[] };
    };
    expect(list.result.tools).toHaveLength(1);
    const unknown = (await handleMessage(s, {
      jsonrpc: "2.0",
      id: 3,
      method: "tools/call",
      params: { name: "delete_everything", arguments: {} },
    })) as { error: { code: number } };
    expect(unknown.error.code).toBe(-32602);
    expect(s.callTool).not.toHaveBeenCalled();
    await handleMessage(s, {
      jsonrpc: "2.0",
      id: 4,
      method: "tools/call",
      params: { name: "whoami", arguments: {} },
    });
    expect(s.callTool).toHaveBeenCalledWith("whoami", {});
  });

  it("refuses bad messages and unknown methods", async () => {
    expect(
      ((await handleMessage(server(), { id: 1 })) as { error: { code: number } }).error.code,
    ).toBe(-32600);
    expect(
      (
        (await handleMessage(server(), { jsonrpc: "2.0", id: 1, method: "resources/list" })) as {
          error: { code: number };
        }
      ).error.code,
    ).toBe(-32601);
  });

  it("answers a batch one message at a time, and refuses an empty or huge one", async () => {
    const out = (await handleBody(server(), [
      { jsonrpc: "2.0", id: 1, method: "ping" },
      { jsonrpc: "2.0", method: "notifications/initialized" },
      { jsonrpc: "2.0", id: 2, method: "ping" },
    ])) as unknown[];
    expect(out).toHaveLength(2);
    expect(await handleBody(server(), [])).toMatchObject({ error: { code: -32600 } });
    expect(
      await handleBody(
        server(),
        Array.from({ length: 21 }, (_, i) => ({ jsonrpc: "2.0", id: i, method: "ping" })),
      ),
    ).toMatchObject({ error: { code: -32600 } });
  });
});
