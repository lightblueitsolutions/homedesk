import { protectedResourceMetadata } from "@/modules/ai-connector/lib/oauth";
import { aiJson, originOf, preflight } from "@/modules/ai-connector/server/http";

// Where an assistant learns how to sign in to the connector link (RFC 9728).
export function GET(request: Request) {
  return aiJson(protectedResourceMetadata(originOf(request)));
}

export function OPTIONS() {
  return preflight();
}
