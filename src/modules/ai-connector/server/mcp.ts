import { PROTOCOL_VERSIONS } from "../lib/oauth";
import { TOOLS, type Tool, type ToolContext } from "./tools";

// The MCP conversation itself (JSON-RPC 2.0 over "Streamable HTTP", answered as plain JSON, no
// server-held state). Only a signed-in assistant reaches this: the route checks its token first.

interface RpcRequest {
  jsonrpc: "2.0";
  id?: string | number | null;
  method: string;
  params?: Record<string, unknown>;
}

type RpcResponse =
  | { jsonrpc: "2.0"; id: string | number | null; result: unknown }
  | { jsonrpc: "2.0"; id: string | number | null; error: { code: number; message: string } };

const INSTRUCTIONS =
  "HomeDesk runs home service and home delivery orders. You act for one signed-in HomeDesk person and can only see and do what their role allows. Call whoami first, then list_workspaces for workspace, stage and branch ids. You may read orders, customers, leads and today's board, create a first entry, move an order's stage and add a customer note. You cannot record money, cancel, delete or change settings: tell the person to use the HomeDesk screens for those. Before creating or changing anything, tell the person what you will do and wait for them to agree.";

function isRequest(v: unknown): v is RpcRequest {
  if (!v || typeof v !== "object" || Array.isArray(v)) return false;
  const r = v as Record<string, unknown>;
  return r.jsonrpc === "2.0" && typeof r.method === "string";
}

const error = (id: RpcRequest["id"], code: number, message: string): RpcResponse => ({
  jsonrpc: "2.0",
  id: id ?? null,
  error: { code, message },
});

function toolListing(t: Tool) {
  return {
    name: t.name,
    title: t.title,
    description: t.description,
    inputSchema: t.inputSchema,
    annotations: {
      title: t.title,
      readOnlyHint: t.readOnly,
      destructiveHint: false,
      idempotentHint: t.readOnly,
      openWorldHint: false,
    },
  };
}

async function one(
  msg: unknown,
  ctx: ToolContext,
  tools: Tool[],
  version: string,
): Promise<RpcResponse | null> {
  if (!isRequest(msg)) return error(null, -32600, "Invalid request.");
  const isNotification = msg.id === undefined;
  if (isNotification) return null;
  switch (msg.method) {
    case "initialize": {
      const asked = msg.params?.protocolVersion;
      const protocolVersion = (PROTOCOL_VERSIONS as readonly unknown[]).includes(asked)
        ? (asked as string)
        : PROTOCOL_VERSIONS[0];
      return {
        jsonrpc: "2.0",
        id: msg.id ?? null,
        result: {
          protocolVersion,
          capabilities: { tools: { listChanged: false } },
          serverInfo: { name: "homedesk", title: "HomeDesk", version },
          instructions: INSTRUCTIONS,
        },
      };
    }
    case "ping":
      return { jsonrpc: "2.0", id: msg.id ?? null, result: {} };
    case "tools/list":
      return { jsonrpc: "2.0", id: msg.id ?? null, result: { tools: tools.map(toolListing) } };
    case "tools/call": {
      const name = msg.params?.name;
      const args = msg.params?.arguments ?? {};
      const tool = tools.find((t) => t.name === name);
      if (!tool) return error(msg.id, -32602, "Unknown tool.");
      if (!args || typeof args !== "object" || Array.isArray(args))
        return error(msg.id, -32602, "Arguments must be an object.");
      let out;
      try {
        out = await tool.run(ctx, args as Record<string, unknown>);
      } catch {
        out = { ok: false, data: { error: "HomeDesk could not do this just now. Try again." } };
      }
      const structured =
        out.data && typeof out.data === "object" && !Array.isArray(out.data)
          ? (out.data as Record<string, unknown>)
          : { result: out.data };
      return {
        jsonrpc: "2.0",
        id: msg.id ?? null,
        result: {
          content: [{ type: "text", text: JSON.stringify(out.data) }],
          structuredContent: structured,
          isError: !out.ok,
        },
      };
    }
    default:
      return error(msg.id, -32601, "Method not found.");
  }
}

/**
 * Answers one HTTP body: a single message or a batch. Returns null when nothing needs an answer
 * (only notifications), which the route sends as 202 Accepted.
 */
export async function handleMcp(
  body: unknown,
  ctx: ToolContext,
  options: { tools?: Tool[]; version?: string } = {},
): Promise<RpcResponse | RpcResponse[] | null> {
  const tools = options.tools ?? TOOLS;
  const version = options.version ?? "1";
  if (Array.isArray(body)) {
    if (body.length === 0 || body.length > 20) return error(null, -32600, "Invalid request.");
    const out: RpcResponse[] = [];
    for (const m of body) {
      const r = await one(m, ctx, tools, version);
      if (r) out.push(r);
    }
    return out.length ? out : null;
  }
  return one(body, ctx, tools, version);
}
