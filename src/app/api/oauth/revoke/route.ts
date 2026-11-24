import { revokeToken } from "@/modules/ai-connector/server/connector";
import { aiJson, preflight, readBody } from "@/modules/ai-connector/server/http";

// Token revocation (RFC 7009): ends the connection. Always answers 200, as the standard says.
export async function POST(request: Request) {
  const body = await readBody(request);
  if (body && typeof body.token === "string") await revokeToken(body.token);
  return aiJson({});
}

export function OPTIONS() {
  return preflight();
}
